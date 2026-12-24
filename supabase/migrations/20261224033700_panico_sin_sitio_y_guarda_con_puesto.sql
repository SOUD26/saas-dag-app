-- Ningún SOS de una cuenta activa se rechaza por no tener sitio, y nadie saca del sitio a un guarda que tiene un puesto.
-- Diagnóstico: fallas F1 y F4 de "otros fallos lógicos de Seguridad" (24 dic 2026). Contrato: docs/alertas-y-panico.md,
-- "Pánico sin sitio y guarda con puesto" (reglas N1 a N9). Prueba: supabase/tests/panico_sin_sitio_y_guarda_con_puesto.sql.
--
-- Lo que estas funciones dejan de traer, a propósito (chequeo barrera):
-- barrera: quita líneas de private.panic_ring: el nombre del lugar ya no se arma aquí (sitio o "en ruta"); lo da su dueña nueva private.panic_place, que agrega "No está de turno" para el guarda sin sitio
-- barrera: quita líneas de private.panic_create: la precisión y la hora del GPS del toque pasan a las variables v_pos_acc y v_pos_at, porque sin GPS al apretar ahora se usa la última ubicación que mandó el teléfono
-- barrera: quita líneas de public.panic_lane_info: se quita la salida vacía cuando no hay sitio, porque el guarda sin sitio ahora recibe off_duty y los contactos de su empresa para los SMS
--
-- Causa (una sola, vista por dos lados): el PERMISO se mira en la asignación (guard_sites) y el PUESTO en las actas
-- (post_handovers), y nada obligaba a que las dos cosas dijeran lo mismo.
--   F4: quitar al guarda del sitio o apagar el sitio no miraba si tenía un puesto: quedaba "en Garita" 10 h o más, sin poder
--       entregar, sin "Sin señales" y sin "Puesto sin guarda".
--   F1: el pánico buscaba el sitio solo entre las asignaciones activas; sin ninguna, las dos puertas (con sesión y con la
--       llave del teléfono) lo RECHAZABAN con "Usted no tiene ningún sitio asignado".
-- Corrección:
--   1. Candado en la tabla (no en cada pantalla): con un puesto en la mano no se desactiva su asignación ni se apaga su
--      sitio, entre por donde entre (función, panel o escritura directa). El mensaje dice quién y en qué puesto.
--   2. El sitio del pánico (private.panic_site_for, misma dueña) también mira el puesto que tiene según las actas y el
--      turno en curso, aunque la asignación haya cambiado.
--   3. Si aun así no hay sitio, el guarda no está trabajando: el pánico se ACEPTA y va por la persona, como el SOS en ruta
--      (site_id vacío), pero no suena a todos: monitoreo; si monitoreo no puede oír, los supervisores; la administración
--      a los 2 minutos sin atender. Mismas dueñas: panic_create, panic_audience, panic_ring, panic_sms_chain.
-- No cambia la firma de ninguna función que usan las apps instaladas. El teléfono del guarda no necesita APK nuevo
-- para que su SOS salga.

-- ───────────────────────── 0. Datos ─────────────────────────
-- Cuándo empezó a sonar a los supervisores el SOS de un guarda que no está de turno (vacío = solo monitoreo todavía).
alter table public.panic_events add column if not exists supervisors_at timestamptz;
-- Desde cuándo está otra vez sin nadie que lo atienda (alguien dijo "voy" y no marcó llegada). Solo la escribe
-- private.panic_help_tick; la lee private.panic_ring para contar el tiempo de la administración.
alter table public.panic_events add column if not exists reopened_at timestamptz;

-- Sin sitio: antes solo supervisor y administrador (SOS en ruta). Ahora también el guarda que no está de turno.
alter table public.panic_events drop constraint if exists panic_events_route_ck;
alter table public.panic_events add constraint panic_events_route_ck
  check (site_id is not null or sender_role in ('supervisor', 'company_admin', 'guard'));

-- ───────────────────────── 1. ¿Qué puesto tiene esta persona en la mano? ─────────────────────────
-- Por la PERSONA y sin mirar la asignación ni si el sitio está encendido (eso es justo lo que hay que poder comparar).
-- Quién cuenta en un puesto lo sigue diciendo private.post_guards, la misma que usa el tablero: con acta de recepción o
-- cubriendo y ya llegó (el supervisor o administrador que cubre, y el guarda enviado que llegó y aún no recibe; R19).
-- Aquí solo se elige a qué puestos preguntarle: los del sitio pedido o, sin sitio, los de los sitios donde la persona
-- recibió, la mandaron a cubrir o está asignada. `stale` = recepción vencida (turno que ya pasó hace horas y nadie
-- cerró): sigue teniendo el puesto hasta que se cierre su turno, que es lo que lo libera. `covering` = cuenta por
-- cubrir, sin acta: de esos solo vale quien el tablero cuenta AHORA (`counts`). Quien llegó a cubrir, nunca recibió y
-- se fue ya no tiene el puesto (no hay turno que cerrarle: nada más lo liberaría).
create or replace function private.guard_post_held(p_guard uuid, p_site uuid default null)
returns table (site_id uuid, post_id uuid, post_name text, since timestamptz, stale boolean, covering boolean)
language sql stable security definer set search_path = ''
as $$
  with c as materialized (
    select p_site as site_id where p_site is not null
    union
    select h.site_id from public.post_handovers h
     where p_site is null and h.actor_id = p_guard and h.kind = 'reception'
    union
    select sh.site_id from public.shift_events e join public.shifts sh on sh.id = e.shift_id
     where p_site is null and e.event = 'covered' and e.covered_by = p_guard and sh.ends_at > now() - interval '12 hours'
    union
    select gs.site_id from public.guard_sites gs where p_site is null and gs.guard_id = p_guard)
  select sp.site_id, sp.id, sp.name, g.since, g.stale, g.reception_id is null
    from c
    join public.site_posts sp on sp.site_id = c.site_id and sp.active
    cross join lateral private.post_guards(sp.id) g
   where g.guard_id = p_guard and (g.reception_id is not null or g.counts)
   order by g.stale, g.since desc
$$;
revoke all on function private.guard_post_held(uuid, uuid) from public, anon, authenticated;

-- El candado común (prueba dos_conexiones/recibir_y_quitar_del_sitio.sh): recibir un puesto toma la fila del puesto
-- (private.submit_handover_do, `for update`) ANTES de mirar la asignación y si el sitio está encendido. Quitar del sitio
-- y apagar el sitio toman aquí las filas de los puestos de ese sitio, siempre en el mismo orden, ANTES de mirar quién
-- tiene un puesto. Así, de dos toques a la vez, el segundo espera al primero y ve lo que dejó: nunca se aceptan los dos.
create or replace function private.site_posts_lock(p_site uuid) returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform 1 from public.site_posts sp where sp.site_id = p_site order by sp.id for update;
end $$;
revoke all on function private.site_posts_lock(uuid) from public, anon, authenticated;

-- Lo mismo para un reloj, que no espera por nadie: toma las filas que estén libres y dice si las tomó todas.
create or replace function private.site_posts_try_lock(p_site uuid) returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_got int;
begin
  select count(*) into v_got
    from (select sp.id from public.site_posts sp where sp.site_id = p_site order by sp.id for update skip locked) x;
  return v_got = (select count(*) from public.site_posts sp where sp.site_id = p_site);
end $$;
revoke all on function private.site_posts_try_lock(uuid) from public, anon, authenticated;

-- ───────────────────────── 1b. Sin el sitio no hay cobertura ─────────────────────────
-- DUEÑA de "qué pasa con la cobertura o la ida de una persona cuando deja de tener el sitio": termina ahí mismo.
--   · Iba EN CAMINO: su ida termina, le llega "Ya no vaya" y la alerta del puesto vuelve a pedir guarda por su dueña
--     (private.cover_alert_sync), igual que cuando alguien avisa "No puedo llegar".
--   · Ya había LLEGADO, no recibió y no cuenta en el puesto (salió o dejó de reportar; si contara, el candado de abajo no
--     deja quitarle el sitio): queda escrito que dejó de cubrir a la hora en que salió, que es lo que el puesto vacío
--     (private.post_empty, R19) entiende como "se fue quien cubría", y esa dueña decide la roja. Se le avisa que queda libre.
-- Sin esto la cobertura seguía abierta sin asignación: al tocar "Llegué", o al volver a entrar al perímetro, la persona
-- contaba en el puesto de un sitio que ya no era suyo y no podía recibirlo (revisión del PR 225, 3.ª vuelta).
-- [p_user] nulo = todas las personas (el sitio se apaga). La llaman solo los dos disparadores de abajo, ya con los
-- candados del sitio y después de comprobar que esa persona no cuenta en ningún puesto.
create or replace function private.cover_end_without_site(p_site uuid, p_user uuid, p_why text, p_site_off boolean) returns int
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_actor text;
  v_role text;
  v_site text;
  v_company uuid;
  x record;
  l record;
  v_text text;
  v_place text;
  v_left timestamptz;
  v_n int := 0;
begin
  select name, company_id into v_site, v_company from public.sites where id = p_site;
  select full_name into v_actor from public.profiles where id = v_uid;
  v_actor := coalesce(v_actor, 'Sistema');
  v_role := case when v_uid is null then 'system' else private.alert_actor_role() end;
  for x in
    select e.id as event_id, e.shift_id, e.covered_by as user_id,
           coalesce(e.covered_by_name, pr.full_name, 'Quien iba') as name,
           case pr.role::text when 'supervisor' then 'supervisor' when 'guard' then 'guard' else 'admin' end as role,
           (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) as arrived_at,
           private.shift_post(sh.id) as post_id, sh.ends_at, sh.cancelled
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and sh.ends_at > now() - interval '12 hours'
      left join public.profiles pr on pr.id = e.covered_by
     where e.event = 'covered' and e.site_id = p_site and (p_user is null or e.covered_by = p_user)
       and private.cover_open(e.id)
     order by e.happened_at, e.id
  loop
    v_place := coalesce((select sp.name from public.site_posts sp where sp.id = x.post_id), v_site);
    if x.arrived_at is null then
      continue when x.cancelled or x.ends_at <= now();  -- ya no iba a ningún lado
      v_text := x.name || ' ya no va a cubrir ' || v_place || ': ' || p_why || ' antes de que llegara. Se le avisó que ya no vaya y queda libre.';
      continue when not private.cover_stand_down(x.event_id, v_text, 'manual', clock_timestamp(), v_uid, v_actor, v_role);
    else
      -- Solo la cobertura que todavía podía contar en el puesto (quien después recibió el puesto ya lo tuvo por su acta).
      select c.left_at into v_left from private.post_cover(x.post_id) c where c.event_id = x.event_id;
      continue when not found;
      v_left := greatest(coalesce(v_left, clock_timestamp()), x.arrived_at);
      v_text := x.name || ' dejó de cubrir ' || v_place || ' a las ' || private.hora(v_company, v_left) || ' sin haber recibido el puesto, y '
                || p_why || ': su cobertura terminó. Se le avisó que queda libre.';
      -- Quien dejó de cubrir es la persona, a la hora en que salió; quién le quitó el sitio queda aparte, en el registro.
      continue when not private.cover_stand_down(x.event_id, v_text, 'manual', v_left, x.user_id, x.name, x.role);
      insert into public.audit_log (company_id, actor, action, target_user, detail)
      values (v_company, v_uid, 'shift_cover_ended_without_site', x.user_id, v_site || ' · ' || v_text);
    end if;
    v_n := v_n + 1;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', left(v_text, 600)
      from public.alerts a where a.cover_event = x.event_id;
    -- Si ya le había salido "no ha llegado", deja de aplicar: ya no tiene que ir.
    for l in
      update public.alerts a
         set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema', resolved_note = left(v_text, 300)
       where a.shift_id = x.shift_id and a.title = 'Dijo que cubría y no ha llegado' and a.resolved_at is null
      returning a.id, a.company_id, a.site_id
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, null, 'Sistema', 'system', 'resolved', left('Caso resuelto · ' || v_text, 600));
    end loop;
    continue when x.ends_at <= now();  -- el turno que cubría ya terminó: no hay a quién avisar ni puesto que pida guarda por esto
    perform private.push_enqueue(x.user_id, v_company, 'alert',
      case when x.arrived_at is null then '✋ Ya no vaya a ' || v_site else '✋ Usted ya no cubre ' || v_site end,
      -- Por qué no va y qué hace ahora (Isaac, 24 dic: "mensaje claro a Beto para que sepa por qué no va y que llame a su
      -- supervisor").
      case when p_site_off then 'El sitio ' || v_site || ' fue desactivado.' else upper(left(p_why, 1)) || substr(p_why, 2) || '.' end
        || ' Usted ya no ' || case when x.arrived_at is null then 'va a cubrir' else 'cubre' end || ' ' || v_place || '. Llame a '
        || case when x.role = 'guard' then 'su supervisor' else 'la administración' end || ' para recibir nuevas instrucciones.',
      'cover_off:' || x.event_id::text, jsonb_build_object('site_id', p_site, 'shift_id', x.shift_id), interval '12 hours');
    -- El puesto vuelve a pedir guarda (si el sitio sigue encendido). No se decide aquí: lo hace la dueña de cada caso.
    -- A QUIÉN LE SUENA no se decide aquí: es la misma llamada de "No puedo llegar" (private.cover_alert_sync con nota),
    -- que hoy suena de una vez a supervisores, monitoreo y administración. Isaac ya cambió esa regla (24 dic: primero
    -- supervisores y monitoreo; al administrador solo si no lo resuelven en 10 minutos, o a la segunda vez en la misma
    -- alerta) y su dueña llega con el PR 226 (private.alert_hold_failed). PUNTO PARA EL PR 226: al cambiar "No puedo
    -- llegar", esta llamada cambia con ella; no se le pone aquí una regla propia.
    if not p_site_off and x.arrived_at is null then
      perform private.cover_alert_sync(p_site, x.post_id, left(v_text, 300), null, v_uid, v_actor, v_role);
    elsif not p_site_off then
      perform private.post_empty_check(x.post_id);
    end if;
  end loop;
  return v_n;
end $$;
revoke all on function private.cover_end_without_site(uuid, uuid, text, boolean) from public, anon, authenticated;

-- ───────────────────────── 2. Con un puesto en la mano no se le quita el sitio ni se apaga el sitio ─────────────────────────
-- Va en la tabla para que valga por todas las puertas: set_site_guards, set_guard_sites, save_site, el panel y cualquier
-- escritura directa. Cuenta también el puesto vencido: ese turno se cierra primero ("Cerrar turno"), que es lo que deja
-- el caso para decidir la falta. El vencimiento de una asignación temporal ya esperaba al guarda (private.temp_assign_tick).
create or replace function private.trg_guard_site_keep_post() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_post text;
  v_name text;
  v_covering boolean;
begin
  if tg_op = 'UPDATE' and not (old.active and (not new.active or new.guard_id <> old.guard_id or new.site_id <> old.site_id)) then
    return new;
  end if;
  if tg_op = 'DELETE' and not old.active then
    return old;
  end if;
  -- Primero el candado de las coberturas del sitio y después sus puestos, en ese orden siempre (el mismo de "Llegué" y de
  -- mandar a cubrir): así un "Llegué" que se cruza con esto pasa antes o después, nunca a medias.
  perform private.cover_lock(old.site_id);
  perform private.site_posts_lock(old.site_id);
  select h.post_name, h.covering into v_post, v_covering from private.guard_post_held(old.guard_id, old.site_id) h limit 1;
  if found then
    select coalesce(full_name, 'El guarda') into v_name from public.profiles where id = old.guard_id;
    if v_covering then
      raise exception '% llegó a cubrir %. No se le puede quitar el sitio mientras cubre ese puesto. Espere a que otro guarda reciba el puesto, o a que lo reciba él y cierre su turno.', coalesce(v_name, 'El guarda'), v_post
        using errcode = '22023';
    end if;
    raise exception '% está en %. Cámbielo de puesto o cierre su turno primero.', coalesce(v_name, 'El guarda'), v_post
      using errcode = '22023';
  end if;
  -- No cuenta en ningún puesto: si iba en camino o había llegado sin recibir, eso termina con la asignación.
  perform private.cover_end_without_site(old.site_id, old.guard_id,
    case when (select auth.uid()) is null then 'su permiso para este sitio terminó' else 'la administración le quitó este sitio' end, false);
  return case tg_op when 'DELETE' then old else new end;
end $$;
revoke all on function private.trg_guard_site_keep_post() from public, anon, authenticated;

drop trigger if exists trg_guard_sites_keep_post on public.guard_sites;
create trigger trg_guard_sites_keep_post before update or delete on public.guard_sites
  for each row execute function private.trg_guard_site_keep_post();

create or replace function private.trg_site_off_keep_post() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_post text;
  v_name text;
  v_covering boolean;
begin
  if not (old.active and not new.active) then
    return new;
  end if;
  perform private.cover_lock(old.id);
  perform private.site_posts_lock(old.id);
  -- Quien cuenta en un puesto de este sitio, con acta o cubriendo (lo mismo que ve el tablero).
  select coalesce(pr.full_name, 'Alguien'), sp.name, g.reception_id is null into v_name, v_post, v_covering
    from public.site_posts sp
    cross join lateral private.post_guards(sp.id) g
    left join public.profiles pr on pr.id = g.guard_id
   where sp.site_id = old.id and sp.active and (g.reception_id is not null or g.counts)
   order by g.stale, g.since desc limit 1;
  if found and v_covering then
    raise exception '% está cubriendo %. Debe terminar la cobertura antes de apagar el sitio. Termina cuando el relevo recibe el puesto; si cubre un supervisor, también cuando toca "Me voy".', v_name, v_post using errcode = '22023';
  end if;
  if found then
    raise exception '% está en %. Cierre su turno antes de apagar el sitio.', v_name, v_post using errcode = '22023';
  end if;
  -- Nadie cuenta en un puesto: quien iba en camino a este sitio, o llegó sin recibir, deja de cubrirlo.
  perform private.cover_end_without_site(old.id, null, 'la administración apagó el sitio', true);
  return new;
end $$;
revoke all on function private.trg_site_off_keep_post() from public, anon, authenticated;

drop trigger if exists trg_sites_off_keep_post on public.sites;
create trigger trg_sites_off_keep_post before update of active on public.sites
  for each row execute function private.trg_site_off_keep_post();

-- ───────────────────────── 3. A qué sitio va el pánico de un guarda ─────────────────────────
-- Misma dueña. Lo nuevo son el 3.º y el 4.º: quien tiene un puesto o un turno en curso manda su pánico a ESE sitio aunque
-- ya no tenga la asignación (o el sitio esté apagado, en datos anteriores al candado). Vacío = no está trabajando y no
-- tiene ningún sitio: el pánico va por la persona (private.panic_off_duty).
create or replace function private.panic_site_for(p_guard uuid, p_site uuid) returns uuid
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    -- el que eligió, si es uno de sus sitios activos
    (select gs.site_id from public.guard_sites gs join public.sites s on s.id = gs.site_id and s.active
      where gs.guard_id = p_guard and gs.site_id = p_site and gs.active),
    -- el del puesto que tiene recibido ahora
    (select (private.guard_duty_now(p_guard) ->> 'site_id')::uuid),
    -- el del puesto donde cuenta ahora (con acta vigente o cubriendo y ya llegó), aunque le hayan quitado el sitio
    (select h.site_id from private.guard_post_held(p_guard) h where not h.stale order by h.since desc limit 1),
    -- el de su turno en curso, aunque no tenga la asignación o hayan apagado el sitio (N3). En curso = ya es su hora, o
    -- llegó antes y ya inició. Tener un turno MÁS TARDE no cuenta: "cuenta similar al del supervisor con el GPS de Beto
    -- en el momento" (Isaac, 24 dic), o sea por la persona.
    (select sh.site_id from public.shifts sh
      where sh.guard_id = p_guard and not coalesce(sh.cancelled, false) and sh.ends_at > now()
        and (sh.starts_at <= now()
             or private.arrival_from(sh.starts_at) <= now()
                and exists (select 1 from public.shift_events x where x.shift_id = sh.id and x.event = 'arrival'))
      order by sh.starts_at desc limit 1),
    -- el de su turno más reciente que ya empezó, en un sitio suyo
    (select sh.site_id from public.shifts sh
       join public.guard_sites gs on gs.guard_id = sh.guard_id and gs.site_id = sh.site_id and gs.active
       join public.sites s on s.id = sh.site_id and s.active
      where sh.guard_id = p_guard and not coalesce(sh.cancelled, false) and private.arrival_from(sh.starts_at) <= now()
      order by sh.starts_at desc limit 1),
    -- cualquiera de sus sitios (el primero por nombre, para que siempre sea el mismo)
    (select gs.site_id from public.guard_sites gs join public.sites s on s.id = gs.site_id and s.active
      where gs.guard_id = p_guard and gs.active order by s.name, s.id limit 1));
$$;
revoke all on function private.panic_site_for(uuid, uuid) from public, anon, authenticated;

-- ───────────────────────── 4. "No está de turno": una sola pregunta ─────────────────────────
-- El SOS de un guarda sin sitio. Toda función que trate distinto a ese pánico le pregunta a esta.
create or replace function private.panic_off_duty(e public.panic_events) returns boolean
language sql immutable set search_path = ''
as $$
  select e.site_id is null and e.sender_role = 'guard'
$$;
revoke all on function private.panic_off_duty(public.panic_events) from public, anon, authenticated;

-- "¿Hay monitoreo?" para ese pánico = alguien de monitoreo a quien le toca (los de turno o, si nadie abrió turno, todos
-- los activos: public.panic_monitor_ids) tiene ahora un teléfono con sesión o una página abierta donde puede sonar.
create or replace function private.panic_monitor_hears(p_company uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.panic_monitor_ids(p_company) m where private.can_hear(m.user_id))
$$;
revoke all on function private.panic_monitor_hears(uuid) from public, anon, authenticated;

-- Dónde es, en palabras: el sitio, "En ruta" (supervisor y administrador) o "No está de turno" (guarda sin sitio).
create or replace function private.panic_place(e public.panic_events) returns text
language sql stable security definer set search_path = ''
as $$
  select case when e.site_id is not null then coalesce((select s.name from public.sites s where s.id = e.site_id), 'Sitio')
              when private.panic_off_duty(e) then 'No está de turno'
              else 'En ruta' end
$$;
revoke all on function private.panic_place(public.panic_events) from public, anon, authenticated;

create or replace function private.panic_title(e public.panic_events) returns text
language sql immutable set search_path = ''
as $$
  select case
    when e.site_id is not null then 'PÁNICO: ' || coalesce(e.sender_name, 'Alguien')
    when e.sender_role = 'guard' then coalesce(e.sender_name, 'Un guarda') || ' pidió ayuda, no está de turno'
    when e.sender_role = 'company_admin' then 'SOS del administrador ' || coalesce(e.sender_name, '')
    else 'SOS del supervisor ' || coalesce(e.sender_name, '') end
$$;
revoke all on function private.panic_title(public.panic_events) from public, anon, authenticated;

-- ───────────────────────── 5. A quién le suena ─────────────────────────
-- Igual que antes, salvo el SOS de un guarda que no está de turno: a los supervisores de la empresa solo desde que el
-- pánico subió a ellos (supervisors_at, lo decide private.panic_ring). Monitoreo, desde el primer segundo. La
-- administración, cuando sube (escalated_at): el de un guarda que no está de turno también lo decide private.panic_ring.
create or replace function private.panic_audience(p_event uuid, p_reason text, p_part text default 'todos')
returns table (user_id uuid, peer boolean)
language sql stable security definer set search_path = ''
as $$
  with e as (select pe.*, private.panic_off_duty(pe) as off_duty from public.panic_events pe where pe.id = p_event),
  picked as (
    select ss.supervisor_id as id, false as peer
      from e join public.supervisor_sites ss on ss.site_id = e.site_id
      join public.profiles p on p.id = ss.supervisor_id and (p.active or p_reason = 'closed')
     where p_reason <> 'escalate'
    union all
    -- En ruta (supervisor o administrador): todos los supervisores de la empresa, desde el primer segundo.
    select p.id, false
      from e join public.profiles p on p.company_id = e.company_id and p.role = 'supervisor'
                                   and (p.active or p_reason = 'closed')
     where e.site_id is null and not e.off_duty and p_reason <> 'escalate'
    union all
    -- Guarda que no está de turno: los supervisores de la empresa, desde que subió a ellos.
    select p.id, false
      from e join public.profiles p on p.company_id = e.company_id and p.role = 'supervisor'
                                   and (p.active or p_reason = 'closed')
     where e.off_duty and e.supervisors_at is not null
    union all
    select m.user_id, false from e cross join lateral public.panic_monitor_ids(e.company_id) m
     where p_reason in ('first', 'repeat', 'reopen')
    union all
    select p.id, false from e join public.profiles p on p.company_id = e.company_id and p.role::text = 'monitoreo'
     where p_reason in ('attended', 'closed') and (p.active or p_reason = 'closed')
    union all
    select p.id, false from e join public.profiles p on p.company_id = e.company_id and p.role = 'company_admin'
     where (p.active or p_reason = 'closed')
       and (p_reason = 'closed' or (p_reason = 'reopen' and not e.off_duty) or e.escalated_at is not null or (p_reason = 'escalate' and not e.off_duty))
    union all
    select pp.user_id, true from e cross join lateral public.panic_peer_ids(e.id) pp
     where p_reason <> 'escalate' and p_part is distinct from 'cadena'
    union all
    select r.user_id, true from e join public.panic_responders r on r.event_id = e.id
     where p_reason in ('attended', 'closed') and e.sender_role = 'guard' and p_part is distinct from 'cadena'
  )
  select k.id, bool_and(k.peer)
    from picked k, e
   where k.id <> e.sender_id and (p_reason <> 'attended' or k.id is distinct from e.attended_by)
   group by k.id
  having p_part is distinct from 'companeros' or bool_and(k.peer)
$$;
revoke all on function private.panic_audience(uuid, text, text) from public, anon, authenticated;

-- ───────────────────────── 6. El aviso ─────────────────────────
-- Cuánto espera el SOS de un guarda que no está de turno, sin que nadie lo atienda, para sonarle a la administración.
-- Único lugar de ese número (Isaac, 24 dic: "Sí, a los 5 minutos"). No puede faltar: un supervisor con el teléfono apagado cuenta como conectado
-- (private.can_hear mira la sesión), así que "no hay nadie conectado" solo no alcanza.
create or replace function private.panic_off_duty_admin_after() returns interval
language sql immutable set search_path = ''
as $$ select interval '5 minutes' $$;
revoke all on function private.panic_off_duty_admin_after() from public, anon, authenticated;

-- El caso de un pánico que se reabrió pasa a la administración: única dueña. La llaman private.panic_help_tick (en el
-- momento, todo pánico) y private.panic_ring (guarda que no está de turno, cuando le toca a la administración).
create or replace function private.panic_case_to_admin(p_event uuid, p_note text) returns void
language plpgsql security definer set search_path = ''
as $$
begin
  update public.alerts a
     set case_state = 'escalated', escalated_at = coalesce(a.escalated_at, now()),
         escalated_name = coalesce(a.escalated_name, 'Sistema'), escalated_auto = coalesce(a.escalated_auto, true)
   where a.source = 'panic' and a.source_id = p_event and a.resolved_at is null and a.case_state <> 'closed';
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
  select a.company_id, a.id, a.site_id, a.guard_id, 'auto_escalated', 'Sistema', 'system', p_note
    from public.alerts a where a.source = 'panic' and a.source_id = p_event;
end $$;
revoke all on function private.panic_case_to_admin(uuid, text) from public, anon, authenticated;

-- Misma función (20261223231900). Cambia solo lo del guarda que no está de turno:
--   · sube a los supervisores (supervisors_at) si monitoreo no puede oír, si ya subió a la administración, a los 2 minutos
--     sin atender ('escalate') o al reabrirse ('reopen');
--   · la administración entra si nadie lo atendió pasado private.panic_off_duty_admin_after(), o antes si NADIE de la
--     cadena (monitoreo y supervisores) puede oír. Si alguien dijo "voy" y no marcó llegada, ese tiempo empieza de nuevo
--     (Isaac, 24 dic: "Primero sin Josselyn"): vuelve a sonar a supervisores y monitoreo, y a ella después. Que la empresa exija monitoreo y no haya nadie de turno lo manda a
--     los supervisores, no a la administración;
--   · el texto: "<nombre> pidió ayuda, no está de turno".
create or replace function private.panic_ring(p_event uuid, p_reason text) returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  e public.panic_events%rowtype;
  v_off boolean;
  v_admin_due boolean;
  v_admin_now boolean := false;
  v_late text;
  v_site text;
  v_where text;
  v_post text := '';
  v_lat double precision;
  v_lng double precision;
  v_at timestamptz;
  v_n int;
  v_key text;
  v_kind text;
  v_title text;
  v_body text;
  v_base jsonb;
  v_peer jsonb := '{}'::jsonb;
  v_ttl interval;
  v_sent int := 0;
  r record;
begin
  if p_reason not in ('first', 'peers', 'escalate', 'repeat', 'reopen', 'attended', 'closed') then
    raise exception 'motivo desconocido: %', p_reason;
  end if;
  select * into e from public.panic_events where id = p_event;
  if e.id is null then return 0; end if;
  if p_reason in ('first', 'peers', 'escalate', 'repeat', 'reopen') and (e.closed_at is not null or e.attended_at is not null) then return 0; end if;
  if p_reason = 'attended' and e.attended_by is null then return 0; end if;
  if p_reason = 'closed' and e.closed_at is null then return 0; end if;
  v_off := private.panic_off_duty(e);

  -- Guarda que no está de turno: 'escalate' lo llama el reloj desde los 2 minutos; solo suena si hay a quién subirlo.
  -- El tiempo de la administración corre desde que el SOS llegó: uno que salió tarde por falta de señal también da esos
  -- minutos a monitoreo y supervisores.
  -- Si alguien dijo "voy" y no marcó llegada, corre desde que volvió a quedar sin nadie.
  v_admin_due := v_off and coalesce(e.reopened_at, e.created_at) <= now() - private.panic_off_duty_admin_after();
  if v_off and p_reason = 'escalate' and e.supervisors_at is not null and (e.escalated_at is not null or not v_admin_due) then
    return 0;
  end if;
  -- ¿Ya le toca a los supervisores?
  if v_off and e.supervisors_at is null and p_reason in ('first', 'repeat', 'reopen', 'escalate')
     and (p_reason in ('reopen', 'escalate') or e.escalated_at is not null or (v_admin_due and p_reason = 'repeat')
          or not private.panic_monitor_hears(e.company_id)) then
    update public.panic_events set supervisors_at = now() where id = e.id and supervisors_at is null
    returning supervisors_at into e.supervisors_at;
  end if;

  -- Primera ola: si ningún supervisor ni monitoreo tiene dónde recibir, o la empresa exige monitoreo y nadie
  -- está de turno, la administración entra desde el primer segundo. El de un guarda que no está de turno sube además
  -- cuando pasa su tiempo sin atender.
  if e.escalated_at is null
     and (v_admin_due and p_reason in ('repeat', 'escalate')
          or (p_reason in ('first', 'repeat') or (v_off and p_reason = 'reopen'))
             and (not exists (select 1 from private.panic_audience(e.id, 'first', 'cadena') a where private.can_hear(a.user_id))
                  or (not v_off
                      and coalesce((select c.monitoring_required from public.companies c where c.id = e.company_id), false)
                      and not exists (select 1 from public.panic_monitor_ids(e.company_id) m where m.on_duty)))) then
    update public.panic_events set escalated_at = now() where id = e.id and escalated_at is null
    returning escalated_at into e.escalated_at;
    v_admin_now := v_off;
    -- El caso de uno que se reabrió pasa a la administración en este momento, no antes.
    if v_off and e.reopen_count > 0 then
      perform private.panic_case_to_admin(e.id, case when v_admin_due then 'La ayuda no marcó llegada y nadie más lo atendió en '
        || extract(epoch from private.panic_off_duty_admin_after())::int / 60 || ' minutos.'
        else 'La ayuda no marcó llegada y no hay supervisores ni monitoreo conectados.' end);
    end if;
  end if;
  -- Lo que se lee cuando ya se cumplió el tiempo de la administración.
  if v_admin_now and v_admin_due then
    v_late := case when e.reopen_count > 0 then 'La ayuda no marcó llegada y nadie más lo atendió en ' else 'Nadie lo atendió en ' end
      || extract(epoch from private.panic_off_duty_admin_after())::int / 60 || ' minutos. Abra la app.';
  end if;

  v_site := private.panic_place(e);
  -- "No está de turno" ya lo dice el título de ese pánico: no se repite.
  v_where := case when v_off then '' else ' · ' || v_site end;
  if p_reason in ('first', 'repeat', 'reopen') then
    v_n := private.ring_mark(e.id);
    v_key := 'panic:' || e.id::text || ':' || v_n;
    v_kind := 'panic';
    v_ttl := interval '15 minutes';
    v_title := '🚨 ' || private.panic_title(e) || v_where;
    v_body := case p_reason when 'first' then 'Presionó el botón de pánico. Abra la app.'
                            when 'reopen' then 'La ayuda no marcó llegada. Vuelve a sonar.'
                            else coalesce(v_late, 'Sigue sin atender. Abra la app.') end;
  elsif p_reason = 'peers' then
    -- Los compañeros de la primera ola: la misma sirena y el mismo número de vez que ya sonó a la cadena (no cuenta
    -- como una vez más). Si la cadena todavía no sonó, no hay nada que completar.
    select g.ring_count into v_n from private.alarm_rings g where g.subject_id = e.id;
    if v_n is null then return 0; end if;
    v_key := 'panic:' || e.id::text || ':' || v_n;
    v_kind := 'panic';
    v_ttl := interval '15 minutes';
    v_title := '🚨 ' || private.panic_title(e) || v_where;
    v_body := 'Presionó el botón de pánico. Abra la app.';
  elsif p_reason = 'escalate' then
    v_n := coalesce((select g.ring_count from private.alarm_rings g where g.subject_id = e.id), 0);
    v_key := 'panic_esc:' || e.id::text || ':' || e.reopen_count;
    v_kind := 'panic';
    v_ttl := interval '15 minutes';
    v_title := '🚨 ' || private.panic_title(e) || ', sin atender' || v_where;
    v_body := coalesce(v_late, 'Nadie lo atendió en 2 minutos. Abra la app.');
  elsif p_reason = 'attended' then
    v_key := 'panic_att:' || e.id::text || ':' || e.reopen_count;
    v_kind := 'panic_attended';
    v_ttl := interval '1 hour';
    v_title := 'Pánico atendido';
    v_body := coalesce(e.attended_name, 'Otra persona') || ' lo está atendiendo.';
  else
    v_key := 'panic_closed:' || e.id::text;
    v_kind := 'panic_closed';
    v_ttl := interval '1 hour';
    v_title := 'Pánico cerrado';
    v_body := '';
  end if;

  v_base := case v_kind
    when 'panic' then jsonb_build_object('event_id', e.id, 'site_id', e.site_id, 'ring', v_n,
                        'sender_name', coalesce(e.sender_name, 'Alguien'), 'site_name', v_site,
                        'sender_phone', coalesce(e.sender_phone, ''))
    when 'panic_attended' then jsonb_build_object('event_id', e.id, 'attended_name', coalesce(e.attended_name, 'Otra persona'))
    else jsonb_build_object('event_id', e.id) end;

  -- Compañeros: puesto de quien lo activó y su última ubicación (la del pánico o, sin GPS, la del último latido).
  if v_kind = 'panic' and e.sender_role = 'guard' then
    select coalesce(po.name, '') into v_post from public.site_posts po where po.id = e.post_id;
    v_lat := e.lat; v_lng := e.lng; v_at := e.happened_at;
    if v_lat is null or v_lng is null then
      select gp.lat, gp.lng, gp.happened_at into v_lat, v_lng, v_at
        from public.guard_presence gp where gp.guard_id = e.sender_id and gp.lat is not null and gp.lng is not null;
    end if;
    v_peer := jsonb_build_object('peer', '1', 'post_name', coalesce(v_post, ''),
                                 'lat', coalesce(v_lat::text, ''), 'lng', coalesce(v_lng::text, ''),
                                 'pos_at', coalesce(to_jsonb(v_at) #>> '{}', ''));
  end if;

  -- Atendido o cerrado: la sirena que todavía no se entregó ya no debe salir (un reintento la encendería en un
  -- teléfono después del "atendido" y nada la apagaría). Se da por vencida y queda dicho por qué.
  if p_reason in ('attended', 'closed') then
    update public.push_outbox o
       set expires_at = now(), last_error = 'ya no hizo falta: se atendió antes de entregarlo'
     where o.subject_id = e.id and o.kind = 'panic' and o.sent_at is null and o.web_heard_at is null
       and o.expires_at > now();
  end if;

  -- Primera ola en dos tiempos: 'first' = la cadena (supervisores, monitoreo y, si ya subió, la administración);
  -- 'peers' = los compañeros del sitio, que es lo caro de calcular. Las demás veces suena a todos juntos.
  for r in select * from private.panic_audience(e.id, case p_reason when 'peers' then 'first' else p_reason end,
                                                case p_reason when 'first' then 'cadena' when 'peers' then 'companeros'
                                                              else 'todos' end) loop
    perform private.push_enqueue(r.user_id, e.company_id, v_kind, v_title, v_body, v_key || ':' || r.user_id::text,
      case when r.peer then v_base || v_peer else v_base end, v_ttl);
    v_sent := v_sent + 1;
  end loop;
  if p_reason = 'first' then
    update public.panic_events set push_sent_at = now() where id = e.id and push_sent_at is null;
  end if;
  return v_sent;
end $$;
revoke all on function private.panic_ring(uuid, text) from public, anon, authenticated;

-- ───────────────────────── 7. Crear el pánico ─────────────────────────
-- Misma dueña (20261223231900). Lo nuevo: un guarda sin sitio (p_site vacío). Va por la persona: empresa de su ficha,
-- sin puesto, con su ubicación al apretar o, sin GPS, la del último latido que mandó su teléfono (pos_*, con su hora).
-- No nace subido a la administración (eso es del SOS en ruta del supervisor y del administrador).
create or replace function private.panic_create(
  p_uid uuid, p_role public.app_role, p_site public.sites, p_post_id uuid, p_id uuid,
  p_lat double precision, p_lng double precision, p_happened_at timestamptz, p_late_reason text,
  p_via text default 'sesion', p_accuracy_m real default null, p_pos_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_prof public.profiles%rowtype;
  v_name text;
  v_new uuid;
  v_route boolean := p_role in ('supervisor', 'company_admin');
  v_off boolean := p_role = 'guard' and p_site.id is null;
  v_company uuid;
  v_site uuid;
  v_site_name text;
  v_has_pos boolean;
  v_pos_lat double precision;
  v_pos_lng double precision;
  v_pos_acc real;
  v_pos_at timestamptz;
  v_pos_old boolean := false;
  e public.panic_events%rowtype;
begin
  -- Presionado mientras la cuenta estaba desactivada: rechazado siempre, aunque hoy esté activa.
  if p_happened_at is not null and private.account_was_off_at(p_uid, least(p_happened_at, now())) then
    raise exception 'Este pánico se presionó cuando la cuenta estaba desactivada; no se envió.' using errcode = '22023';
  end if;
  select * into v_prof from public.profiles where id = p_uid;
  v_name := v_prof.full_name;
  if v_route or v_off then
    -- Va por la persona. Si una app anterior mandó un sitio o un puesto, no cuenta.
    v_company := v_prof.company_id;
    p_post_id := null;
  else
    v_company := p_site.company_id;
    v_site := p_site.id;
    v_site_name := p_site.name;
    if p_post_id is not null and not exists (
         select 1 from public.site_posts p where p.id = p_post_id and p.site_id = v_site) then
      p_post_id := null;
    end if;
  end if;
  if v_company is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_has_pos := (v_route or v_off) and p_lat between -90 and 90 and p_lng between -180 and 180;
  if v_has_pos then
    v_pos_lat := p_lat; v_pos_lng := p_lng;
    v_pos_acc := case when p_accuracy_m >= 0 then p_accuracy_m end;
    v_pos_at := least(coalesce(p_pos_at, private.device_time(p_happened_at)), now());
  elsif v_off then
    -- Sin GPS al apretar: lo último que dijo su teléfono, con su hora (puede ser de hace rato; la pantalla lo dice).
    select gp.lat, gp.lng, gp.accuracy_m, gp.happened_at into v_pos_lat, v_pos_lng, v_pos_acc, v_pos_at
      from public.guard_presence gp
     where gp.guard_id = p_uid and gp.lat is not null and gp.lng is not null
     order by gp.happened_at desc limit 1;
    v_pos_old := found;
  end if;

  -- ── Primer tiempo ──
  -- El mismo pánico puede llegar dos veces a la vez (carril del teléfono y cola de la app, o un reintento que
  -- se cruzó con la respuesta): el segundo no es un error, es "ya estaba".
  insert into public.panic_events (id, company_id, site_id, post_id, sender_id, sender_role, sender_name,
                                   sender_phone, lat, lng, happened_at, offline, late_reason, via,
                                   escalated_at, pos_lat, pos_lng, pos_accuracy_m, pos_at)
  values (p_id, v_company, v_site, p_post_id, p_uid, p_role, v_name, v_prof.phone,
          p_lat, p_lng, private.device_time(p_happened_at), private.is_offline(p_happened_at),
          coalesce(p_late_reason, case when private.is_offline(p_happened_at) then 'atraso' end), coalesce(p_via, 'sesion'),
          case when v_route then now() end,
          v_pos_lat, v_pos_lng, v_pos_acc, v_pos_at)
  on conflict (id) do nothing
  returning id into v_new;
  if v_new is null then
    if exists (select 1 from public.panic_events where id = p_id and sender_id = p_uid) then
      -- Un reintento contesta al instante; si le falta algo, vuelve a disparar el segundo tiempo (aparte).
      perform private.panic_finish_kick(p_id, true);
      return p_id;
    end if;
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  insert into private.panic_todo (event_id) values (p_id) on conflict (event_id) do nothing;
  select * into e from public.panic_events where id = p_id;

  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_company, p_uid, 'panic_triggered', p_uid,
          p_id::text || case when p_late_reason = 'sesion_cerrada' then ' (llave de pánico, sin sesión)'
                             when p_via = 'llave' then ' (carril propio del teléfono)'
                             when v_route then ' (en ruta)' else '' end
                     || case when v_off then ' (no está de turno, sin sitio)' else '' end);

  -- El segundo tiempo (compañeros y, si hace falta, el número) va en otra transacción, cuando esta se confirme.
  perform private.panic_finish_kick(p_id);

  -- La alerta va de última: su número toma el candado de la numeración (sin esperar; si está ocupado, nace sin
  -- número y se lo pone el segundo tiempo) y así lo retiene solo hasta confirmar, que es enseguida.
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
  values (v_company, v_site, p_post_id, case when p_role = 'guard' then p_uid end,
          'panic', p_id, 'red', 'PÁNICO',
          case when v_route
               then private.panic_title(e) || ', en ruta (no está en un sitio).'
                    || case when v_has_pos then '' else ' Sin ubicación al apretar.' end
               when v_off
               then private.panic_title(e) || ' (no tiene ningún sitio asignado).'
                    || case when v_has_pos then ''
                            when v_pos_old then ' Sin ubicación al apretar: se muestra la última que mandó su teléfono ('
                                                || private.hora(v_company, v_pos_at) || ').'
                            else ' Sin ubicación: llámelo.' end
               else v_name || ' presionó el botón de pánico en ' || v_site_name end
          || case when p_late_reason = 'sesion_cerrada' then '. Llegó sin sesión: su teléfono tenía la sesión cerrada.' else '' end);
  return p_id;
end $$;
revoke all on function private.panic_create(uuid, public.app_role, public.sites, uuid, uuid, double precision,
  double precision, timestamptz, text, text, real, timestamptz) from public, anon, authenticated;

-- ───────────────────────── 8. Las dos puertas del guarda ya no rechazan por el sitio ─────────────────────────
create or replace function public.trigger_panic(
  p_id uuid, p_site_id uuid, p_post_id uuid default null, p_lat double precision default null,
  p_lng double precision default null, p_happened_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  v_site public.sites%rowtype;
  v_old public.panic_events%rowtype;
begin
  if p_id is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  select * into v_old from public.panic_events where id = p_id;
  if found then
    if v_old.sender_id is distinct from v_uid then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    perform private.panic_finish_kick(p_id, true);
    return p_id;
  end if;
  if v_role = 'guard' then
    -- El pánico no se rechaza por el sitio: si el elegido no es suyo (o no eligió), va al que dice la regla; y si no
    -- tiene ninguno, va por la persona ("no está de turno").
    select * into v_site from public.sites where id = private.panic_site_for(v_uid, p_site_id);
    if not found then
      v_site := null;
    end if;
  elsif v_role in ('supervisor', 'company_admin') then
    v_site := null;
    p_post_id := null;
  else
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.panic_create(v_uid, v_role, v_site, p_post_id, p_id, p_lat, p_lng, p_happened_at, null, 'sesion');
end $$;
revoke all on function public.trigger_panic(uuid, uuid, uuid, double precision, double precision, timestamptz) from public, anon;
grant execute on function public.trigger_panic(uuid, uuid, uuid, double precision, double precision, timestamptz) to authenticated;

create or replace function private.panic_by_ticket(
  p_ticket text, p_id uuid, p_site_id uuid, p_post_id uuid, p_lat double precision, p_lng double precision,
  p_happened_at timestamptz, p_late_reason text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  t private.panic_tickets%rowtype;
  g public.profiles%rowtype;
  v_site public.sites%rowtype;
  v_old public.panic_events%rowtype;
begin
  if p_id is null or coalesce(p_ticket, '') = '' then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  select * into t from private.panic_tickets
   where token_hash = encode(extensions.digest(p_ticket, 'sha256'), 'hex') and issued_at > now() - interval '30 days';
  if not found then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into v_old from public.panic_events where id = p_id;
  if found then
    if v_old.sender_id is distinct from t.guard_id then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    perform private.panic_finish_kick(p_id, true);
    return p_id;
  end if;
  select p.* into g from public.profiles p join public.companies c on c.id = p.company_id and c.active
   where p.id = t.guard_id and p.role = 'guard';
  -- Cuenta desactivada: rechazado siempre (Isaac, 2026-12-18).
  if not found or not g.active then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- Sin ningún sitio no se rechaza: va por la persona ("no está de turno").
  select * into v_site from public.sites where id = private.panic_site_for(g.id, p_site_id) and company_id = g.company_id;
  if not found then
    v_site := null;
  end if;
  -- Tope contra una llave robada: 5 pánicos con llave en 10 min.
  perform pg_advisory_xact_lock(hashtext('panic-ticket:' || g.id::text));
  if (select count(*) from public.panic_events e
       where e.sender_id = g.id and (e.via = 'llave' or e.late_reason = 'sesion_cerrada')
         and e.created_at > now() - interval '10 minutes') >= 5 then
    raise exception 'demasiados pánicos seguidos sin sesión' using errcode = '42501';
  end if;
  update private.panic_tickets set last_used_at = now() where token_hash = t.token_hash;
  return private.panic_create(g.id, 'guard', v_site, p_post_id, p_id, p_lat, p_lng, p_happened_at, p_late_reason, 'llave');
end $$;
revoke all on function private.panic_by_ticket(text, uuid, uuid, uuid, double precision, double precision, timestamptz, text)
  from public, anon, authenticated;

-- ───────────────────────── 9. El SMS de respaldo va a la misma gente ─────────────────────────
-- Misma dueña (20261223064300). Lo nuevo: el guarda sin sitio. Monitoreo primero; los supervisores a la vez solo si nadie
-- de monitoreo tiene teléfono anotado, y si no en la segunda ola, con la administración.
create or replace function private.panic_sms_chain(p_site uuid, p_sender uuid)
returns table (user_id uuid, name text, phone text, wave integer)
language sql stable security definer set search_path = ''
as $$
  with me as (select role, company_id, role in ('supervisor', 'company_admin') as route,
                     role = 'guard' and p_site is null as off_duty
                from public.profiles where id = p_sender),
  s as (select id, company_id from public.sites where id = p_site and not coalesce((select route from me), false)),
  picked as (
    select ss.supervisor_id as id, 1 as wave
      from s join public.supervisor_sites ss on ss.site_id = s.id
    union all
    select m.user_id, 1 from s cross join lateral public.panic_monitor_ids(s.company_id) m
    union all
    -- compañeros del sitio: igual que panic_audience, solo cuando lo manda un guarda
    select pp.user_id, 1 from s cross join lateral private.panic_peers(s.id, p_sender) pp
     where (select role from me) = 'guard'
    union all
    select p.id, 2 from s join public.profiles p on p.company_id = s.company_id and p.role = 'company_admin'
    union all
    -- en ruta
    select p.id, 1 from me join public.profiles p on p.company_id = me.company_id and p.role in ('supervisor', 'company_admin')
     where me.route
    union all
    select m.user_id, 1 from me cross join lateral public.panic_monitor_ids(me.company_id) m
     where me.route or me.off_duty
    union all
    -- guarda que no está de turno
    select p.id,
           case when exists (select 1 from public.panic_monitor_ids(me.company_id) m
                               join public.profiles mp on mp.id = m.user_id and mp.active
                              where nullif(btrim(coalesce(mp.phone, '')), '') is not null) then 2 else 1 end
      from me join public.profiles p on p.company_id = me.company_id and p.role = 'supervisor'
     where me.off_duty
    union all
    select p.id, 2 from me join public.profiles p on p.company_id = me.company_id and p.role = 'company_admin'
     where me.off_duty
  )
  select distinct on (btrim(p.phone)) p.id, p.full_name, btrim(p.phone), min(k.wave) over (partition by p.id)
    from picked k join public.profiles p on p.id = k.id and p.active
   where k.id <> p_sender and nullif(btrim(coalesce(p.phone, '')), '') is not null
   order by btrim(p.phone), k.wave, p.full_name;
$$;
revoke all on function private.panic_sms_chain(uuid, uuid) from public, anon, authenticated;

-- Lo que el teléfono del guarda guarda para su pánico. Sin sitio ya no devuelve una lista vacía: devuelve la cadena de
-- "no está de turno" y lo dice (`off_duty`), para que el SMS no diga "en su sitio".
create or replace function public.panic_lane_info(p_site uuid default null) returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_site uuid;
  v_name text;
begin
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_site := private.panic_site_for(v_uid, p_site);
  select name into v_name from public.sites where id = v_site;
  return jsonb_build_object(
    'site_id', v_site, 'site_name', v_name, 'off_duty', v_site is null,
    'contacts', coalesce((select jsonb_agg(jsonb_build_object('name', c.name, 'phone', c.phone, 'wave', c.wave) order by c.wave, c.name)
                            from private.panic_sms_chain(v_site, v_uid) c), '[]'::jsonb));
end $$;
revoke all on function public.panic_lane_info(uuid) from public, anon;
grant execute on function public.panic_lane_info(uuid) to authenticated;

-- ───────────────────────── 11. El permiso temporal del enviado a cubrir vence con la misma pregunta ─────────────────────────
-- Misma función (20261224021700). Solo cambia a quién le pregunta si la persona sigue en un puesto de ese sitio: antes
-- miraba las actas por su cuenta; ahora le pregunta a private.guard_post_held, la misma del candado de arriba. Así el
-- reloj nunca intenta quitar una asignación que el candado va a rechazar (también espera a quien llegó a cubrir y no
-- ha recibido). Y toma primero los puestos del sitio y después la asignación, en el mismo orden que quien manda a cubrir
-- (el puesto y después la asignación): al revés se cruzaban (prueba dos_conexiones/enviado_a_la_vez.sh, P1). Si alguien
-- tiene tomado un puesto de ese sitio justo ahora, lo deja para el minuto siguiente.
-- barrera: quita líneas de private.temp_assign_tick: deja de leer private.post_occupants por su cuenta; "sigue en un puesto de ese sitio" lo responde private.guard_post_held, que además cuenta a quien cubre y ya llegó
create or replace function private.temp_assign_tick() returns integer
language plpgsql security definer set search_path = '' as $$
declare
  t record;
  v_n int := 0;
begin
  for t in select * from public.guard_temp_assignments a
            where a.ended_at is null and a.valid_until <= now() and private.temp_assign_until(a.id) <= now()
            order by a.guard_id, a.site_id, a.id
  loop
    -- Los dos candados del sitio en su orden de siempre y sin esperar: si alguien lo tiene, queda para el minuto siguiente.
    if not private.cover_lock(t.site_id, false) or not private.site_posts_try_lock(t.site_id) then
      continue;
    end if;
    -- Primero la fila y después mirar si hay otro envío: si lo están mandando otra vez justo ahora, esa fila está tomada y se
    -- deja para el minuto siguiente (el reloj no espera por nadie).
    perform 1 from public.guard_sites g where g.guard_id = t.guard_id and g.site_id = t.site_id for update skip locked;
    if not found and exists (select 1 from public.guard_sites g where g.guard_id = t.guard_id and g.site_id = t.site_id) then
      continue;
    end if;
    if exists (select 1 from private.guard_post_held(t.guard_id, t.site_id)) then
      continue;  -- sigue en el puesto: no se le quita la asignación a media guardia
    end if;
    if not exists (select 1 from public.guard_temp_assignments o
                    where o.guard_id = t.guard_id and o.site_id = t.site_id and o.id <> t.id and o.ended_at is null
                      and private.temp_assign_until(o.id) > now()) then
      perform set_config('app.temp_assign', 'on', true);
      update public.guard_sites set active = false
       where guard_id = t.guard_id and site_id = t.site_id and temp;
      perform set_config('app.temp_assign', 'off', true);
    end if;
    update public.guard_temp_assignments set ended_at = now() where id = t.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function private.temp_assign_tick() from public, anon, authenticated;

-- ───────────────────────── 12. ¿Cuáles SOS de "no está de turno" me tocan como alarma? ─────────────────────────
-- La pantalla roja no vuelve a decidir a quién le toca: le pregunta al servidor, que responde con la misma audiencia
-- del aviso (private.panic_audience, primer aviso de la cadena). Así el supervisor que cubre monitoreo la ve desde el
-- primer segundo, y el supervisor a secas desde que el pánico subió a los supervisores.
create or replace function public.panic_off_duty_mine() returns setof uuid
language sql stable security definer set search_path = ''
as $$
  select pe.id
    from public.panic_events pe
   where pe.company_id = private.user_company()
     and pe.closed_at is null and pe.attended_at is null
     and pe.created_at > now() - interval '12 hours'
     and private.panic_off_duty(pe)
     and exists (select 1 from private.panic_audience(pe.id, 'first', 'cadena') a where a.user_id = (select auth.uid()))
$$;
revoke all on function public.panic_off_duty_mine() from public, anon;
grant execute on function public.panic_off_duty_mine() to authenticated;

-- ───────────────────────── 13. Un solo orden de candados para quien cambia las asignaciones de un sitio ─────────────────────────
-- 4.ª vuelta de la revisión, falla 1. Los disparadores de arriba toman private.cover_lock DESPUÉS de la fila de la
-- asignación (un disparador por fila corre con la fila ya tomada), y mandar a cubrir toma primero private.cover_lock y
-- después la fila (permiso temporal del enviado): guardar los guardas de un sitio a la vez que mandaban a alguien daba
-- "deadlock detected" (85 de 160 cruces). El orden es uno solo y es el de siempre: primero el sitio (cover_lock), después
-- sus puestos, después las asignaciones y al final los turnos. Las cinco funciones que guardan asignaciones lo toman al
-- entrar; los disparadores lo vuelven a pedir (ya lo tienen) para la escritura directa que no pase por ellas.
-- 5.ª vuelta, falla 1. Antes que el candado del sitio va la FILA del sitio, para quien la cambia: la app apaga un sitio con
-- un update directo a public.sites (site_data.dart, setSiteActive), que ya tiene la fila cuando su disparador pide
-- cover_lock. save_site hacía lo contrario y los dos se esperaban (22 de 100 cruces). Ahora save_site toma primero la fila
-- y la toma con "for no key update", que no frena a quien da de alta un turno o una alerta de ese sitio (llave foránea):
-- con "for update" la frenaba, y mandar a cubrir (candado del sitio, después el alta) volvía a cruzarse con ella.
-- El orden completo, con quién toma qué, está en el contrato de turnos ("Un solo orden de candados") y en
-- docs/modulos-y-turnos.md; lo vigila supabase/tests/dos_conexiones/orden_de_candados_por_parejas.sh.
create or replace function private.sites_lock(p_sites uuid[]) returns void
language plpgsql security definer set search_path = ''
as $$
declare s uuid;
begin
  for s in select distinct x from unnest(p_sites) x where x is not null order by 1 loop
    perform private.cover_lock(s);
    perform private.site_posts_lock(s);
  end loop;
end $$;
revoke all on function private.sites_lock(uuid[]) from public, anon, authenticated;

-- Igual que en 20261129002656, más el candado al entrar.
CREATE OR REPLACE FUNCTION public.set_site_guards(p_site uuid, p_items jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_company uuid;
  v_name text;
  v_guards uuid[] := '{}';
  it jsonb;
  v_guard uuid;
begin
  select company_id, name into v_company, v_name from public.sites where id = p_site;
  if v_company is null or not private.is_admin_of(v_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- Antes de tocar ninguna asignación: el orden único del sitio (el mismo de mandar a cubrir y de "Llegué").
  perform private.sites_lock(array[p_site]);
  if jsonb_typeof(coalesce(p_items, '[]'::jsonb)) <> 'array' then
    raise exception 'datos inválidos' using errcode = '22023';
  end if;
  for it in select x from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) t(x) loop
    v_guard := private.try_uuid(it ->> 'guard_id');
    if v_guard is null or v_guard = any (v_guards) or not exists (
         select 1 from public.profiles where id = v_guard and company_id = v_company and role = 'guard') then
      raise exception 'Revise los guardas elegidos.' using errcode = '22023';
    end if;
    perform private.guard_site_put(v_company, v_guard, p_site, private.try_uuid(it ->> 'post_id'));
    v_guards := v_guards || v_guard;
  end loop;
  update public.guard_sites set active = false
   where site_id = p_site and active and not (guard_id = any (v_guards));
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'site_guards_set', v_name || ': ' || cardinality(v_guards) || ' guardas');
end $function$;

-- Igual que en 20261129002656, más el candado al entrar.
CREATE OR REPLACE FUNCTION public.set_guard_sites(p_guard uuid, p_items jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_company uuid;
  v_name text;
  v_sites uuid[] := '{}';
  it jsonb;
  v_site uuid;
begin
  select company_id, full_name into v_company, v_name from public.profiles where id = p_guard and role = 'guard';
  if v_company is null or not private.is_admin_of(v_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if jsonb_typeof(coalesce(p_items, '[]'::jsonb)) <> 'array' then
    raise exception 'datos inválidos' using errcode = '22023';
  end if;
  -- Antes de tocar ninguna asignación: el orden único de cada sitio que tiene o que va a tener, siempre en el mismo orden.
  perform private.sites_lock(array(
    select gs.site_id from public.guard_sites gs where gs.guard_id = p_guard
    union
    select private.try_uuid(x ->> 'site_id') from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) t(x)));
  for it in select x from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) t(x) loop
    v_site := private.try_uuid(it ->> 'site_id');
    if v_site is null or v_site = any (v_sites) then
      raise exception 'Revise los sitios: cada sitio una sola vez.' using errcode = '22023';
    end if;
    perform private.guard_site_put(v_company, p_guard, v_site, private.try_uuid(it ->> 'post_id'));
    v_sites := v_sites || v_site;
  end loop;
  update public.guard_sites set active = false
   where guard_id = p_guard and active and not (site_id = any (v_sites));
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_company, (select auth.uid()), 'guard_sites_set', p_guard, cardinality(v_sites) || ' sitios');
end $function$;

-- Igual que en 20261219153700, más el candado del sitio después de su fila, que ahora se toma "for no key update".
CREATE OR REPLACE FUNCTION public.save_site(p_site_id uuid, p_payload jsonb, p_submit boolean DEFAULT false)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  v_new boolean := p_site_id is null;
  v_company uuid;
  v_site public.sites%rowtype;
  v_admin boolean;
  v_id uuid;
  v_status text;
  v_name text;
  v_lat double precision;
  v_lng double precision;
  v_radius int;
  v_client uuid;
  v_client_name text;
  v_rounds boolean;
  v_rounds_every int;
  v_visitors boolean;
  v_survey jsonb;
  v_assign_on boolean;
  v_assign jsonb := '{}'::jsonb;   -- guarda -> puesto
  p jsonb;
  i jsonb;
  c jsonb;
  g text;
  v_post_id uuid;
  v_post public.site_posts%rowtype;
  v_pname text;
  v_from time;
  v_to time;
  v_hours int;
  v_req int;
  v_duty int;
  v_days smallint[];
  v_orders text;
  v_sort int := 0;
  v_type public.implement_types%rowtype;
  v_impl uuid;
  v_qty int;
  v_contact uuid;
  v_cname text;
  v_trained date;
  v_keep_posts uuid[] := '{}';
  v_keep_impl uuid[] := '{}';
  v_keep_contacts uuid[] := '{}';
begin
  if v_role is null or v_role not in ('super_admin', 'company_admin', 'supervisor') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'datos inválidos' using errcode = '22023';
  end if;

  -- ---- Empresa y permisos ----
  if v_new then
    if v_role = 'super_admin' then
      v_company := private.try_uuid(p_payload ->> 'company_id');
      if v_company is null or not exists (select 1 from public.companies where id = v_company) then
        raise exception 'indica la empresa' using errcode = '22023';
      end if;
    else
      v_company := private.user_company();
    end if;
  else
    -- El orden único: primero la fila del sitio (sin frenar las altas que solo la mencionan), después el candado del
    -- sitio. Es el mismo orden del apagado, que escribe la fila directo desde la app.
    select * into v_site from public.sites where id = p_site_id for no key update;
    if not found then
      raise exception 'sitio no encontrado' using errcode = '42501';
    end if;
    perform private.sites_lock(array[p_site_id]);
    v_company := v_site.company_id;
  end if;

  v_admin := private.is_admin_of(v_company);
  if not v_admin then
    if v_role <> 'supervisor' or v_company is distinct from private.user_company() then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    if not v_new and (v_site.proposed_by is distinct from v_uid or v_site.status = 'approved') then
      raise exception 'solo puedes cambiar tus propuestas que aún no están aprobadas' using errcode = '42501';
    end if;
  end if;

  -- ---- Datos del sitio ----
  v_name := private.norm_text(p_payload ->> 'name');
  if v_name is null then
    raise exception 'escribe el nombre del sitio' using errcode = '22023';
  end if;
  begin
    v_lat := (p_payload ->> 'lat')::double precision;
    v_lng := (p_payload ->> 'lng')::double precision;
    v_radius := coalesce((p_payload ->> 'radius_m')::int, 100);
  exception when others then
    raise exception 'la ubicación no es válida' using errcode = '22023';
  end;
  if v_lat is null or v_lng is null or v_lat not between -90 and 90 or v_lng not between -180 and 180 then
    raise exception 'marca la ubicación del sitio en el mapa' using errcode = '22023';
  end if;
  if v_radius not between 10 and 5000 then
    raise exception 'el perímetro debe estar entre 10 y 5000 metros' using errcode = '22023';
  end if;

  v_client := private.try_uuid(p_payload ->> 'client_id');
  if v_client is not null and not exists (
       select 1 from public.clients cl where cl.id = v_client and cl.company_id = v_company) then
    raise exception 'cliente inválido' using errcode = '22023';
  end if;
  v_client_name := case when v_client is null then private.norm_text(p_payload ->> 'proposed_client_name') end;

  begin
    v_rounds := coalesce((p_payload ->> 'rounds_required')::boolean, false);
    v_rounds_every := case when v_rounds then (p_payload ->> 'rounds_every_minutes')::int end;
    v_visitors := coalesce((p_payload ->> 'visitor_control')::boolean, false);
    v_assign_on := v_admin and coalesce((p_payload ->> 'assign_guards')::boolean, false);
  exception when others then
    raise exception 'servicios inválidos' using errcode = '22023';
  end;
  if v_rounds and (v_rounds_every is null or v_rounds_every not between 15 and 1440) then
    raise exception 'indica cada cuánto se hacen las rondas (entre 15 minutos y 24 horas)' using errcode = '22023';
  end if;
  if v_visitors and (v_new or not v_site.visitor_control) and not exists (
       select 1 from public.company_modules m
       where m.company_id = v_company and m.module = 'ingresos' and m.enabled) then
    raise exception 'el control de visitas es un módulo aparte: pide que lo activen para tu empresa' using errcode = '22023';
  end if;

  v_survey := coalesce(p_payload -> 'survey', '{}'::jsonb);
  if jsonb_typeof(v_survey) <> 'object' then
    raise exception 'levantamiento inválido' using errcode = '22023';
  end if;

  -- ---- Crear o actualizar el sitio ----
  if v_new then
    v_status := case when v_admin then 'approved' when p_submit then 'pending' else 'draft' end;
    insert into public.sites (company_id, client_id, name, lat, lng, radius_m, active, status, address,
                              proposed_by, submitted_at, approved_by, approved_at, proposed_client_name,
                              rounds_required, rounds_every_minutes, visitor_control,
                              survey, survey_at, survey_by)
    values (v_company, v_client, v_name, v_lat, v_lng, v_radius, v_status = 'approved', v_status,
            p_payload ->> 'address',
            case when v_admin then null else v_uid end,
            case when v_status = 'pending' then now() end,
            case when v_admin then v_uid end,
            case when v_admin then now() end,
            v_client_name, v_rounds, v_rounds_every, v_visitors,
            v_survey,
            case when v_survey <> '{}'::jsonb then now() end,
            case when v_survey <> '{}'::jsonb then v_uid end)
    returning id into v_id;
    if not v_admin then
      insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (v_uid, v_id, v_company);
    end if;
  else
    v_id := p_site_id;
    update public.sites set
      client_id = v_client,
      name = v_name,
      lat = v_lat,
      lng = v_lng,
      radius_m = v_radius,
      address = p_payload ->> 'address',
      proposed_client_name = v_client_name,
      rounds_required = v_rounds,
      rounds_every_minutes = v_rounds_every,
      visitor_control = v_visitors,
      survey = v_survey,
      survey_at = case when v_survey is distinct from v_site.survey then now() else survey_at end,
      survey_by = case when v_survey is distinct from v_site.survey then v_uid else survey_by end,
      status = case when not v_admin and p_submit then 'pending' else status end,
      submitted_at = case when not v_admin and p_submit then now() else submitted_at end
    where id = v_id;
  end if;

  -- ---- Puestos, su inventario y sus guardas ----
  if jsonb_typeof(coalesce(p_payload -> 'posts', '[]'::jsonb)) <> 'array' then
    raise exception 'puestos inválidos' using errcode = '22023';
  end if;
  for p in select x from jsonb_array_elements(coalesce(p_payload -> 'posts', '[]'::jsonb)) as t(x) loop
    v_pname := private.norm_text(p ->> 'name');
    if v_pname is null then
      raise exception 'cada puesto necesita un nombre' using errcode = '22023';
    end if;
    begin
      v_from := coalesce((p ->> 'cover_from')::time, '06:00'::time);
      v_to := coalesce((p ->> 'cover_to')::time, v_from);
      v_hours := coalesce((p ->> 'shift_hours')::int, 12);
      v_req := coalesce((p ->> 'guards_required')::int, 1);
      -- Guardas a la vez: si quien guarda no lo manda (app anterior), el puesto conserva el suyo; uno nuevo nace con 1.
      v_duty := case when (p ->> 'guards_on_duty') is not null then least(50, greatest(1, (p ->> 'guards_on_duty')::int)) end;
      v_days := case when jsonb_typeof(p -> 'days') = 'array'
                     then array(select (d)::smallint from jsonb_array_elements_text(p -> 'days') as e(d))
                     else '{1,2,3,4,5,6,7}'::smallint[] end;
    exception when others then
      raise exception 'el horario del puesto "%" no es válido', v_pname using errcode = '22023';
    end;
    if v_hours not between 1 and 24 then
      raise exception 'el turno del puesto "%" debe durar entre 1 y 24 horas', v_pname using errcode = '22023';
    end if;
    if v_req not between 0 and 50 then
      raise exception 'revisa los guardas requeridos del puesto "%"', v_pname using errcode = '22023';
    end if;
    if cardinality(v_days) = 0 or not (v_days <@ '{1,2,3,4,5,6,7}'::smallint[]) then
      raise exception 'elige los días del puesto "%"', v_pname using errcode = '22023';
    end if;
    v_orders := nullif(btrim(coalesce(p ->> 'orders', '')), '');
    if length(v_orders) > 4000 then
      raise exception 'las consignas del puesto "%" son demasiado largas', v_pname using errcode = '22023';
    end if;

    v_post_id := private.try_uuid(p ->> 'id');
    if v_post_id is not null then
      select * into v_post from public.site_posts where id = v_post_id and site_id = v_id for update;
      if not found then
        raise exception 'puesto inválido' using errcode = '22023';
      end if;
      update public.site_posts set
        name = v_pname, cover_from = v_from, cover_to = v_to, shift_hours = v_hours, days = v_days,
        guards_required = v_req, guards_on_duty = coalesce(v_duty, guards_on_duty), orders = v_orders,
        orders_updated_at = case when v_orders is distinct from v_post.orders then now() else orders_updated_at end,
        sort_order = v_sort, active = true
      where id = v_post_id;
    else
      insert into public.site_posts (company_id, site_id, name, cover_from, cover_to, shift_hours, days,
                                     guards_required, guards_on_duty, orders, orders_updated_at, sort_order)
      values (v_company, v_id, v_pname, v_from, v_to, v_hours, v_days, v_req, coalesce(v_duty, 1), v_orders,
              case when v_orders is not null then now() end, v_sort)
      returning id into v_post_id;
    end if;
    v_keep_posts := v_keep_posts || v_post_id;
    v_sort := v_sort + 1;

    if jsonb_typeof(coalesce(p -> 'implements', '[]'::jsonb)) <> 'array' then
      raise exception 'implementos inválidos en el puesto "%"', v_pname using errcode = '22023';
    end if;
    for i in select x from jsonb_array_elements(coalesce(p -> 'implements', '[]'::jsonb)) as t(x) loop
      v_impl := private.try_uuid(i ->> 'id');
      select * into v_type from public.implement_types
       where id = private.try_uuid(i ->> 'type_id') and company_id = v_company;
      if not found or (v_impl is null and not v_type.active) then
        raise exception 'tipo de implemento inválido en el puesto "%"', v_pname using errcode = '22023';
      end if;
      begin
        v_qty := coalesce((i ->> 'quantity')::int, 1);
      exception when others then
        v_qty := 0;
      end;
      if v_qty not between 1 and 10000 then
        raise exception 'revisa la cantidad de % en el puesto "%"', v_type.name, v_pname using errcode = '22023';
      end if;
      if v_impl is not null then
        update public.site_implements set
          post_id = v_post_id, type_id = v_type.id, label = i ->> 'label', serial = i ->> 'serial',
          quantity = v_qty, active = true
        where id = v_impl and site_id = v_id;
        if not found then
          raise exception 'implemento inválido' using errcode = '22023';
        end if;
      else
        insert into public.site_implements (company_id, site_id, post_id, type_id, label, serial, quantity)
        values (v_company, v_id, v_post_id, v_type.id, i ->> 'label', i ->> 'serial', v_qty)
        returning id into v_impl;
      end if;
      v_keep_impl := v_keep_impl || v_impl;
    end loop;

    if v_assign_on and jsonb_typeof(p -> 'guards') = 'array' then
      for g in select x from jsonb_array_elements_text(p -> 'guards') as t(x) loop
        if private.try_uuid(g) is null or not exists (
             select 1 from public.profiles pr
             where pr.id = private.try_uuid(g) and pr.company_id = v_company and pr.role = 'guard' and pr.active) then
          raise exception 'guarda inválido' using errcode = '22023';
        end if;
        if v_assign ? g then
          raise exception 'un guarda solo puede tener un puesto por sitio' using errcode = '22023';
        end if;
        v_assign := v_assign || jsonb_build_object(g, v_post_id);
      end loop;
    end if;
  end loop;

  if cardinality(v_keep_posts) = 0 then
    raise exception 'el sitio necesita al menos un puesto' using errcode = '22023';
  end if;
  update public.site_posts set active = false
   where site_id = v_id and active and not (id = any (v_keep_posts));
  update public.site_implements set active = false
   where site_id = v_id and active and not (id = any (v_keep_impl));

  if v_assign_on then
    update public.guard_sites set active = false
     where site_id = v_id and active and not (v_assign ? guard_id::text);
    for g in select k from jsonb_object_keys(v_assign) as t(k) loop
      update public.guard_sites set active = true, post_id = (v_assign ->> g)::uuid
       where site_id = v_id and guard_id = g::uuid;
      if not found then
        insert into public.guard_sites (guard_id, site_id, company_id, active, post_id)
        values (g::uuid, v_id, v_company, true, (v_assign ->> g)::uuid);
      end if;
    end loop;
  end if;

  -- ---- Administradores y contactos del cliente ----
  if jsonb_typeof(coalesce(p_payload -> 'contacts', '[]'::jsonb)) <> 'array' then
    raise exception 'contactos inválidos' using errcode = '22023';
  end if;
  for c in select x from jsonb_array_elements(coalesce(p_payload -> 'contacts', '[]'::jsonb)) as t(x) loop
    v_contact := private.try_uuid(c ->> 'id');
    v_cname := private.norm_text(c ->> 'full_name');
    if v_cname is null then
      raise exception 'cada contacto necesita su nombre' using errcode = '22023';
    end if;
    begin
      v_trained := nullif(c ->> 'trained_at', '')::date;
    exception when others then
      raise exception 'la fecha de capacitación de % no es válida', v_cname using errcode = '22023';
    end;
    if v_trained > current_date then
      raise exception 'la fecha de capacitación no puede ser futura' using errcode = '22023';
    end if;
    if v_contact is not null then
      update public.site_contacts set
        full_name = v_cname,
        job_title = private.norm_text(c ->> 'job_title'),
        phone = private.norm_phone(c ->> 'phone'),
        email = private.norm_email(c ->> 'email'),
        is_admin = coalesce((c ->> 'is_admin')::boolean, false),
        trained_by = case when v_trained is distinct from trained_at
                          then case when v_trained is null then null else v_uid end
                          else trained_by end,
        trained_at = v_trained,
        active = true
      where id = v_contact and site_id = v_id;
      if not found then
        raise exception 'contacto inválido' using errcode = '22023';
      end if;
    else
      insert into public.site_contacts (company_id, site_id, full_name, job_title, phone, email, is_admin,
                                        trained_at, trained_by)
      values (v_company, v_id, v_cname, private.norm_text(c ->> 'job_title'), private.norm_phone(c ->> 'phone'),
              private.norm_email(c ->> 'email'), coalesce((c ->> 'is_admin')::boolean, false),
              v_trained, case when v_trained is not null then v_uid end)
      returning id into v_contact;
    end if;
    v_keep_contacts := v_keep_contacts || v_contact;
  end loop;
  update public.site_contacts set active = false
   where site_id = v_id and active and not (id = any (v_keep_contacts));

  return v_id;
end $function$;

-- ───────────────────────── 14. Mandar a cubrir vuelve a mirar el sitio con el candado tomado ─────────────────────────
-- 4.ª vuelta, falla 2. Igual que en 20261223235500, más la comprobación después de private.cover_lock.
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
  -- Con el candado en la mano se vuelve a mirar el sitio: si lo apagaron mientras esta petición esperaba, ya no se manda a
  -- nadie (antes solo se miraba al entrar, y la persona quedaba en camino a un sitio apagado). Vale para todas las puertas.
  if not exists (select 1 from public.sites s where s.id = v_site.id and s.active) then
    raise exception 'Ese sitio está apagado: ya no se manda a nadie a cubrirlo. Si necesita guarda ahí, encienda el sitio primero.' using errcode = '22023';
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

-- ───────────────────────── 15. El supervisor al que le quitan el sitio: la misma regla que el guarda ─────────────────────────
-- 4.ª vuelta, falla 3 (PENDIENTE de que Isaac la vea). "Nadie figura en un puesto de un sitio que ya no es suyo" miraba la
-- asignación del guarda y no la del supervisor: Sahir iba a cubrir Garita, le quitaban Portal de "Sitios que supervisa"
-- y seguía en camino o contando en un sitio que ya no podía ver. Ahora: si cuenta en un puesto, no se le quita el sitio
-- hasta que termine de cubrir; si iba en camino o llegó y ya no está, su ida o su cobertura termina (la misma dueña,
-- private.cover_end_without_site).
create or replace function private.trg_supervisor_site_keep_post() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_post text;
  v_name text;
begin
  if tg_op = 'UPDATE' and new.supervisor_id = old.supervisor_id and new.site_id = old.site_id then
    return new;
  end if;
  perform private.cover_lock(old.site_id);
  perform private.site_posts_lock(old.site_id);
  select h.post_name into v_post from private.guard_post_held(old.supervisor_id, old.site_id) h limit 1;
  if found then
    select coalesce(full_name, 'El supervisor') into v_name from public.profiles where id = old.supervisor_id;
    raise exception '% está cubriendo %. No se le puede quitar el sitio hasta que termine de cubrir ese puesto. Termina cuando toca "Me voy" o cuando el relevo recibe el puesto.', coalesce(v_name, 'El supervisor'), v_post
      using errcode = '22023';
  end if;
  perform private.cover_end_without_site(old.site_id, old.supervisor_id, 'la administración le quitó este sitio', false);
  return case tg_op when 'DELETE' then old else new end;
end $$;
revoke all on function private.trg_supervisor_site_keep_post() from public, anon, authenticated;

drop trigger if exists trg_supervisor_sites_keep_post on public.supervisor_sites;
create trigger trg_supervisor_sites_keep_post before update or delete on public.supervisor_sites
  for each row execute function private.trg_supervisor_site_keep_post();

-- Igual que en 20261128181815, más el candado al entrar.
CREATE OR REPLACE FUNCTION public.set_site_supervisors(p_site uuid, p_supervisor_ids uuid[])
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_site public.sites%rowtype;
  v_ids uuid[] := coalesce(p_supervisor_ids, '{}');
  v_bad int;
  v_added text;
  v_removed text;
begin
  select * into v_site from public.sites where id = p_site;
  if not found or not coalesce(private.is_admin_of(v_site.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  perform private.sites_lock(array[p_site]);
  select count(*) into v_bad from unnest(v_ids) x
   where not private.profile_in(x, v_site.company_id, 'supervisor');
  if v_bad > 0 then
    raise exception 'Hay personas que no son supervisores de esta empresa.' using errcode = '22023';
  end if;

  select string_agg(p.full_name, ', ' order by p.full_name) into v_removed
    from public.supervisor_sites ss join public.profiles p on p.id = ss.supervisor_id
   where ss.site_id = p_site and not (ss.supervisor_id = any(v_ids));
  select string_agg(p.full_name, ', ' order by p.full_name) into v_added
    from public.profiles p
   where p.id = any(v_ids)
     and not exists (select 1 from public.supervisor_sites ss where ss.site_id = p_site and ss.supervisor_id = p.id);

  delete from public.supervisor_sites where site_id = p_site and not (supervisor_id = any(v_ids));
  insert into public.supervisor_sites (supervisor_id, site_id, company_id)
  select x, p_site, v_site.company_id from unnest(v_ids) x
   where not exists (select 1 from public.supervisor_sites ss where ss.site_id = p_site and ss.supervisor_id = x);

  if v_added is not null or v_removed is not null then
    insert into public.audit_log (company_id, actor, action, detail)
    values (v_site.company_id, (select auth.uid()), 'site_supervisors_set',
            v_site.name || coalesce(' · agregó: ' || v_added, '') || coalesce(' · quitó: ' || v_removed, ''));
  end if;
  return (select count(*) from public.supervisor_sites where site_id = p_site)::int;
end $function$;

-- Igual que en 20261128181815, más el candado al entrar.
CREATE OR REPLACE FUNCTION public.set_supervisor_sites(p_supervisor uuid, p_site_ids uuid[])
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_company uuid;
  v_name text;
  v_ids uuid[] := coalesce(p_site_ids, '{}');
  v_bad int;
  v_added text;
  v_removed text;
begin
  select company_id, full_name into v_company, v_name
    from public.profiles where id = p_supervisor and role = 'supervisor';
  if v_company is null or not coalesce(private.is_admin_of(v_company), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  perform private.sites_lock(array(
    select ss.site_id from public.supervisor_sites ss where ss.supervisor_id = p_supervisor
    union
    select x from unnest(v_ids) x));
  select count(*) into v_bad from unnest(v_ids) x
   where not exists (select 1 from public.sites s where s.id = x and s.company_id = v_company);
  if v_bad > 0 then
    raise exception 'Hay sitios que no son de esta empresa.' using errcode = '22023';
  end if;

  select string_agg(s.name, ', ' order by s.name) into v_removed
    from public.supervisor_sites ss join public.sites s on s.id = ss.site_id
   where ss.supervisor_id = p_supervisor and not (ss.site_id = any(v_ids));
  select string_agg(s.name, ', ' order by s.name) into v_added
    from public.sites s
   where s.id = any(v_ids)
     and not exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = p_supervisor and ss.site_id = s.id);

  delete from public.supervisor_sites where supervisor_id = p_supervisor and not (site_id = any(v_ids));
  insert into public.supervisor_sites (supervisor_id, site_id, company_id)
  select p_supervisor, x, v_company from unnest(v_ids) x
   where not exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = p_supervisor and ss.site_id = x);

  if v_added is not null or v_removed is not null then
    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (v_company, (select auth.uid()), 'supervisor_sites_set', p_supervisor,
            coalesce(v_name, 'Supervisor') || coalesce(' · agregó: ' || v_added, '') || coalesce(' · quitó: ' || v_removed, ''));
  end if;
  return (select count(*) from public.supervisor_sites where supervisor_id = p_supervisor)::int;
end $function$;

-- ───────────────────────── 16. Dos funciones que cambian varios sitios de una vez, en el mismo orden ─────────────────────────
-- Las halló el mapa de candados de la 5.ª vuelta: dos administradores ordenando la lista de sitios a la vez se cruzaban
-- (cada una tomaba las filas en el orden de su lista). Iguales a las vigentes, más tomar las filas por id al entrar.
CREATE OR REPLACE FUNCTION public.set_client_sites(p_client uuid, p_sites uuid[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_company uuid;
  v_name text;
begin
  select company_id, name into v_company, v_name from public.clients where id = p_client;
  if v_company is null or not private.is_admin_of(v_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if exists (select 1 from unnest(coalesce(p_sites, '{}')) s(id)
              where not exists (select 1 from public.sites st where st.id = s.id and st.company_id = v_company)) then
    raise exception 'Hay un sitio que no es de esta empresa.' using errcode = '22023';
  end if;
  -- Varias filas de sitios se toman siempre en el mismo orden (id): dos pantallas guardando a la vez no se cruzan.
  perform 1 from public.sites s where s.company_id = v_company and (s.client_id = p_client or s.id = any (coalesce(p_sites, '{}')))
    order by s.id for no key update;
  update public.sites set client_id = null
   where client_id = p_client and not (id = any (coalesce(p_sites, '{}')));
  update public.sites set client_id = p_client, proposed_client_name = null
   where id = any (coalesce(p_sites, '{}')) and client_id is distinct from p_client;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'client_sites_set', v_name || ': ' || coalesce(cardinality(p_sites), 0) || ' sitios');
end $function$;

CREATE OR REPLACE FUNCTION public.set_sites_order(p_company uuid, p_sites uuid[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_company is null or not private.is_admin_of(p_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if exists (select 1 from unnest(coalesce(p_sites, '{}')) x(id)
              where not exists (select 1 from public.sites s where s.id = x.id and s.company_id = p_company)) then
    raise exception 'hay sitios de otra empresa' using errcode = '42501';
  end if;
  -- Varias filas de sitios se toman siempre en el mismo orden (id): dos pantallas guardando a la vez no se cruzan.
  perform 1 from public.sites s where s.company_id = p_company order by s.id for no key update;
  update public.sites s set list_order = o.pos
    from unnest(p_sites) with ordinality o(id, pos)
   where s.id = o.id and s.company_id = p_company;
  update public.sites s set list_order = null
   where s.company_id = p_company and s.list_order is not null and not (s.id = any (coalesce(p_sites, '{}')));
end $function$;

-- ───────────────────────── 17. El reloj no decide cuándo sube el SOS de un guarda que no está de turno ─────────────────────────
-- La de siempre (candado_avisos_push). Cambia solo eso: para ese SOS le pregunta a private.panic_ring en vez de marcar
-- ella misma la subida a la administración a los 2 minutos.
CREATE OR REPLACE FUNCTION private.panic_admin_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  e record;
  n int := 0;
begin
  for e in
    select pe.id,
           pe.push_sent_at is null as never_rang,
           pe.escalated_at is null and not private.panic_off_duty(pe)
             and coalesce(pe.happened_at, pe.created_at) < now() - interval '2 minutes'
             and pe.created_at > now() - interval '2 hours' as to_admin,
           -- Guarda que no está de turno: a quién le toca ya (supervisores, administración) lo decide private.panic_ring;
           -- si no hay nadie nuevo, no hace nada.
           private.panic_off_duty(pe)
             and coalesce(pe.happened_at, pe.created_at) < now() - interval '2 minutes'
             and pe.created_at > now() - interval '2 hours' as off_climbs,
           coalesce(g.last_ring_at, pe.created_at) <= now() - make_interval(mins => private.alarm_repeat_minutes()) as again
      from public.panic_events pe
      left join private.alarm_rings g on g.subject_id = pe.id
     where pe.closed_at is null and pe.attended_at is null
       and pe.created_at > now() - interval '12 hours'
     order by pe.created_at
     for update of pe skip locked
  loop
    begin
      if e.never_rang then
        perform private.panic_ring(e.id, 'first');
        n := n + 1;
      end if;
      if e.to_admin then
        update public.panic_events set escalated_at = now() where id = e.id and escalated_at is null;
        if found then
          perform private.panic_ring(e.id, 'escalate');
          n := n + 1;
        end if;
      end if;
      -- Si en esta misma pasada le toca repetir, la repetición ya lo sube: nadie recibe dos avisos juntos.
      if e.off_climbs and not e.again then
        if private.panic_ring(e.id, 'escalate') > 0 then n := n + 1; end if;
      end if;
      if e.again and not e.never_rang then
        perform private.panic_ring(e.id, 'repeat');
        n := n + 1;
      end if;
    exception when others then
      perform private.server_error('panic_admin_tick', sqlerrm);
    end;
  end loop;
  if exists (select 1 from public.push_outbox
              where kind in ('panic', 'panic_attended', 'panic_closed')
                and sent_at is null and tries < 3 and expires_at > now()
                and created_at < now() - interval '10 seconds'
                and (claimed_at is null or claimed_at < now() - interval '50 seconds')) then
    perform private.push_call(null);
  end if;
  return n;
end $function$;
revoke all on function private.panic_admin_tick() from public, anon, authenticated;

-- ───────────────────────── 18. Alguien dijo "voy" y no marcó llegada ─────────────────────────
-- La de siempre (20261222083700). Cambia solo el SOS de un guarda que no está de turno (Isaac, 24 dic: "Primero sin
-- Josselyn"): al reabrirse no sube a la administración; la sube private.panic_ring cuando pasa su tiempo sin que nadie lo
-- atienda, o de una vez si no hay supervisores ni monitoreo conectados. Y el mensaje nombra el botón que existe: "Llegué" si va por la persona.
-- barrera: quita líneas de private.panic_help_tick: pasar el caso a la administración (alerta y expediente) lo hace ahora su dueña private.panic_case_to_admin, con lo mismo
CREATE OR REPLACE FUNCTION private.panic_help_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  e record;
  n int := 0;
  v_hm text;
  v_btn text;
begin
  for e in
    select pe.id, pe.company_id, pe.site_id, pe.post_id, pe.attended_name, pe.attended_role::text as attended_role, pe.help_eta,
           private.panic_off_duty(pe) as off_duty
      from public.panic_events pe
     where pe.closed_at is null and pe.attended_at is not null and pe.help_arrived_at is null and pe.help_eta <= now()
       and pe.created_at > now() - interval '12 hours'
     for update skip locked
  loop
    v_hm := private.hora(e.company_id, e.help_eta);
    v_btn := case when e.site_id is null then '"Llegué"' else '"Llegué al sitio"' end;
    update public.panic_events
       set attended_by = null, attended_name = null, attended_at = null, help_eta = null,
           escalated_at = case when e.off_duty then null else now() end, reopened_at = now(), reopen_count = reopen_count + 1
     where id = e.id;
    update public.alerts a
       set severity = 'red', attend_state = 'tarde', attend_orig_sev = null
     where a.source = 'panic' and a.source_id = e.id and a.resolved_at is null and a.case_state <> 'closed';
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'escalated',
           'El pánico vuelve a sonar: ' || coalesce(e.attended_name, 'quien atendía')
           || case when e.attended_role = 'monitoreo' then ' lo atendía a distancia y a las ' || v_hm || ' nadie había marcado ' || v_btn || '.'
                   else ' dijo que llegaba a las ' || v_hm || ' y nadie marcó ' || v_btn || '.' end
      from public.alerts a where a.source = 'panic' and a.source_id = e.id;
    if not e.off_duty then
      perform private.panic_case_to_admin(e.id, 'El pánico volvió a sonar: nadie marcó llegada antes de las ' || v_hm || '.');
    end if;
    if e.site_id is not null then
      insert into public.site_log (id, company_id, site_id, post_id, author_name, author_label, category, body, happened_at)
      values (gen_random_uuid(), e.company_id, e.site_id, e.post_id, 'Sistema', 'Sistema', 'panico',
              'El pánico vuelve a sonar: nadie marcó llegada antes de las ' || v_hm, now());
    end if;
    begin
      perform private.panic_ring(e.id, 'reopen');
    exception when others then
      perform private.server_error('panic_help_tick', sqlerrm);
    end;
    n := n + 1;
  end loop;
  return n;
end $function$;
revoke all on function private.panic_help_tick() from public, anon, authenticated;
