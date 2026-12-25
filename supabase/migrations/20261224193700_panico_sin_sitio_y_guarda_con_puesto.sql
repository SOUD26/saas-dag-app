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
--      a los 5 minutos sin atender. Mismas dueñas: panic_create, panic_audience, panic_ring, panic_sms_chain.
-- No cambia la firma de ninguna función que usan las apps instaladas. El teléfono del guarda no necesita APK nuevo
-- para que su SOS salga.

-- ───────────────────────── 0. Datos ─────────────────────────
-- Cuándo empezó a sonar a los supervisores el SOS de un guarda que no está de turno (vacío = no les toca: hay monitoreo).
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

-- ── EL CANDADO DEL PUESTO: una sola función lo toma, y de una sola manera ──
-- Causa de los choques de las vueltas 4 a 7 de la revisión: siete funciones tomaban la fila del puesto cada una por su cuenta y
-- con `for update`. Ese modo no solo ordena a quienes cambian quién está en el puesto: frena también a todo el que escribe
-- ALGO SOBRE ese puesto (una línea de bitácora, una alerta, un turno), porque esa fila nueva menciona al puesto y la base le
-- pide una llave compartida. Así "Cerrar caso", que solo anota en la bitácora, se esperaba con "Me voy" y con "Recibir".
-- Regla: la fila del puesto se toma SOLO aquí, por sitio y dentro del sitio por puesto, y con `for no key update`. Dos que cambian quién está en un puesto pasan
-- de uno en uno; quien solo escribe sobre el puesto no toma nada y no espera a nadie (tampoco un pánico).
-- Quién la llama: private.cover_lock (todos los puestos de un sitio) y quien cambia un puesto que ya sabe cuál es (recibir,
-- entregar, cambiar de puesto, cerrar turno y el reloj del puesto vacío).
-- p_wait = false es para los relojes: no esperan por nadie; si algún puesto está tomado, no se quedan con ninguno y dicen false.
-- Lo vigilan una_regla_un_dueno.sql R21 (nadie más la toma) y dos_conexiones/orden_de_candados_por_parejas.sh (nadie choca).
create or replace function private.posts_lock(p_posts uuid[], p_wait boolean default true) returns boolean
language plpgsql security definer set search_path = ''
as $$
begin
  if p_wait then
    perform 1 from public.site_posts sp where sp.id = any(p_posts) order by sp.site_id, sp.id for no key update;
    return true;
  end if;
  begin
    perform 1 from public.site_posts sp where sp.id = any(p_posts) order by sp.site_id, sp.id for no key update nowait;
    return true;
  exception when lock_not_available then
    return false;  -- al deshacer este bloque se sueltan los que sí alcanzó a tomar
  end;
end $$;
revoke all on function private.posts_lock(uuid[], boolean) from public, anon, authenticated;

-- El candado del sitio (20261223073700): el sitio y después todos sus puestos. Antes pedía los puestos con una llave compartida,
-- que solo esperaba a quien recibía porque ese los tomaba con `for update`. Ahora los toma como todos: el orden y a quién
-- espera son los mismos, y ya no hace falta otra función para "el sitio y además sus puestos".
-- barrera: quita líneas de private.cover_lock: la fila de los puestos la toma su dueña nueva, private.posts_lock
create or replace function private.cover_lock(p_site uuid, p_wait boolean default true) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if p_wait then
    perform pg_advisory_xact_lock(hashtextextended('cover:' || p_site::text, 0));
    return private.posts_lock(array(select sp.id from public.site_posts sp where sp.site_id = p_site));
  end if;
  begin
    if not pg_try_advisory_xact_lock(hashtextextended('cover:' || p_site::text, 0)) then
      return false;
    end if;
    if not private.posts_lock(array(select sp.id from public.site_posts sp where sp.site_id = p_site), false) then
      raise exception using errcode = 'lock_not_available';
    end if;
    return true;
  exception when lock_not_available then
    return false;  -- al deshacer este bloque también se suelta el candado del sitio
  end;
end $$;
revoke all on function private.cover_lock(uuid, boolean) from public, anon, authenticated;

-- Igual que la publicada (recibir y entregar); cambia solo de quién sale el candado del puesto.
-- barrera: quita líneas de private.submit_handover_do: la fila del puesto la toma su dueña nueva, private.posts_lock
create or replace function private.submit_handover_do(p_post_id uuid, p_kind text, p_items jsonb, p_note text, p_device_id uuid, p_shift_id uuid, p_orders_seen boolean, p_lat double precision, p_lng double precision, p_client_id uuid, p_at timestamp with time zone, p_offline boolean)
 RETURNS TABLE(r_id uuid, r_result text, r_severity text, r_detail text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  v_post public.site_posts%rowtype;
  v_site public.sites%rowtype;
  v_prev public.post_handovers%rowtype;
  v_compare uuid;
  v_related uuid;
  v_no_delivery boolean := false;
  v_id uuid;
  v_expected int;
  v_given int;
  rec record;
  v_status text;
  v_counted int;
  v_note text;
  v_exp_status text;
  v_exp_count int;
  v_base int;
  v_worse boolean;
  v_diff boolean;
  v_item_sev text;
  v_sev text;
  v_mismatch boolean := false;
  v_issues boolean := false;
  v_weapon boolean := false;
  v_license boolean;
  v_lines text[] := '{}';
  v_desc text;
  v_title text;
  v_result text;
begin
  if p_kind is null or p_kind not in ('delivery', 'reception', 'inventory') then
    raise exception 'tipo de acta inválido' using errcode = '22023';
  end if;
  -- Un acta a la vez por puesto.
  perform private.posts_lock(array[p_post_id]);
  select * into v_post from public.site_posts where id = p_post_id and active;
  if not found then
    raise exception 'puesto no encontrado' using errcode = '42501';
  end if;
  select * into v_site from public.sites where id = v_post.site_id;

  if p_kind in ('delivery', 'reception') then
    if v_role is distinct from 'guard' or not v_site.active or not exists (
         select 1 from public.guard_sites gs
         where gs.site_id = v_site.id and gs.guard_id = v_uid and gs.active) then
      raise exception '%', private.site_not_yours(v_uid, v_site.id) using errcode = '42501';
    end if;
  elsif not coalesce(private.is_admin_of(v_site.company_id)
                     or (v_role = 'supervisor' and private.sees_site(v_site.id)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = v_site.id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;
  if p_shift_id is not null and not exists (
       select 1 from public.shifts s where s.id = p_shift_id and s.site_id = v_site.id and s.guard_id = v_uid) then
    raise exception 'turno inválido' using errcode = '22023';
  end if;

  -- Cada implemento activo del puesto debe venir exactamente una vez.
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    raise exception 'lista de implementos inválida' using errcode = '22023';
  end if;
  select count(*) into v_expected from public.site_implements where post_id = p_post_id and active;
  select count(distinct si.id) into v_given
    from jsonb_array_elements(p_items) as x(item)
    join public.site_implements si
      on si.id = private.try_uuid(x.item ->> 'implement_id') and si.post_id = p_post_id and si.active;
  if v_given <> v_expected or jsonb_array_length(p_items) <> v_expected then
    raise exception 'la lista de implementos está incompleta o no corresponde al puesto' using errcode = '22023';
  end if;

  -- ¿Contra qué se compara una recepción?
  if p_kind = 'reception' and v_post.guards_on_duty > 1 then
    -- Cupo mayor a 1: si ya lo tiene, nada; si está lleno, reemplaza al que lleva más tiempo (sin entrega);
    -- si hay lugar libre, se compara con la última entrega del puesto.
    if exists (select 1 from private.post_occupants(p_post_id) oc where oc.guard_id = v_uid) then
      null;
    elsif (select count(*) from private.post_occupants(p_post_id) oc where oc.guard_id <> v_uid)
          >= v_post.guards_on_duty then
      v_no_delivery := true;
      select oc.guard_id into v_related from private.post_occupants(p_post_id) oc
       where oc.guard_id <> v_uid order by oc.since asc limit 1;
    else
      select * into v_prev from public.post_handovers
       where post_id = p_post_id and kind in ('delivery', 'inventory') and created_at > now() - interval '15 days'
       order by created_at desc, id desc limit 1;
      if found then
        v_compare := v_prev.id;
        v_related := v_prev.actor_id;
      end if;
    end if;
  end if;
  select * into v_prev from public.post_handovers
   where post_id = p_post_id order by created_at desc, id desc limit 1;
  if found and p_kind = 'reception' and v_post.guards_on_duty = 1 then
    if v_prev.kind = 'reception' and v_prev.actor_id = v_uid then
      null;                               -- vuelve a recibir el mismo guarda: solo cuenta lo que empeoró
    elsif v_prev.kind = 'reception' then
      v_no_delivery := true;              -- el turno anterior recibió y nunca entregó
      v_related := v_prev.actor_id;
    else
      v_compare := v_prev.id;             -- entrega (o inventario) más reciente
      v_related := v_prev.actor_id;
    end if;
  end if;

  perform set_config('app.in_handover', 'on', true);

  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, shift_id, device_id,
                                     compared_to, orders_seen_at, note, lat, lng, created_at,
                                     client_id, happened_at, offline)
  values (v_site.company_id, v_site.id, p_post_id, p_kind, v_uid, p_shift_id, p_device_id, v_compare,
          case when p_orders_seen then coalesce(v_post.orders_updated_at, now()) end,
          left(private.norm_text(p_note), 1000), p_lat, p_lng, clock_timestamp(),
          p_client_id, p_at, p_offline)
  returning id into v_id;

  for rec in
    select si.id, si.status as cur_status, si.quantity, si.last_counted, si.label, si.serial,
           t.name as type_name, t.severity as type_sev, t.tracking, t.needs_weapon_license,
           x.item
    from public.site_implements si
    join public.implement_types t on t.id = si.type_id
    join jsonb_array_elements(p_items) as x(item) on private.try_uuid(x.item ->> 'implement_id') = si.id
    where si.post_id = p_post_id and si.active
    order by t.sort_order, t.name, si.label
  loop
    v_status := rec.item ->> 'status';
    if v_status is null or v_status not in ('ok', 'damaged', 'missing') then
      raise exception 'marca el estado de %', rec.type_name using errcode = '22023';
    end if;
    v_counted := null;
    if rec.tracking = 'count' then
      begin
        v_counted := (rec.item ->> 'counted')::int;
      exception when others then
        v_counted := null;
      end;
      if v_counted is null or v_counted not between 0 and 10000 then
        raise exception 'escribe cuántas unidades de % hay', rec.type_name using errcode = '22023';
      end if;
      if v_counted < rec.quantity then
        v_status := 'missing';          -- faltan unidades
      end if;
    end if;
    v_note := left(private.norm_text(rec.item ->> 'note'), 300);

    v_exp_status := null;
    v_exp_count := null;
    if v_compare is not null then
      select hi.status, hi.counted into v_exp_status, v_exp_count
        from public.post_handover_items hi
       where hi.handover_id = v_compare and hi.implement_id = rec.id;
    end if;

    insert into public.post_handover_items (handover_id, implement_id, status, counted, note,
                                            expected_status, expected_count)
    values (v_id, rec.id, v_status, v_counted, v_note, v_exp_status, v_exp_count);

    -- ¿Empeoró respecto a lo último que se sabía?
    v_base := least(coalesce(rec.last_counted, rec.quantity), rec.quantity);
    v_worse := private.status_rank(v_status) > private.status_rank(rec.cur_status)
               or (rec.tracking = 'count' and v_counted < v_base);
    -- ¿No cuadra con la entrega?
    v_diff := v_exp_status is not null and (
                private.status_rank(v_status) > private.status_rank(v_exp_status)
                or (rec.tracking = 'count' and v_exp_count is not null and v_counted < v_exp_count));

    v_item_sev := null;
    if v_worse then
      v_item_sev := case when v_status = 'missing' then rec.type_sev else private.sev_down(rec.type_sev) end;
    end if;
    if v_diff then
      v_mismatch := true;
      v_item_sev := private.sev_max(v_item_sev, 'orange');
      if v_status = 'missing' then
        v_item_sev := private.sev_max(v_item_sev, rec.type_sev);
      end if;
    end if;
    if v_status <> 'ok' then
      v_issues := true;
    end if;
    -- Recibe arma o munición (aunque sea incompleta).
    if rec.needs_weapon_license and (v_status <> 'missing' or coalesce(v_counted, 0) > 0) then
      v_weapon := true;
    end if;

    if v_item_sev is not null then
      v_sev := private.sev_max(v_sev, v_item_sev);
      v_desc := rec.type_name || coalesce(' ' || rec.label, '') || coalesce(' (serie ' || rec.serial || ')', '');
      v_lines := v_lines || (
        v_desc || ': '
        || case v_status when 'missing' then 'falta' when 'damaged' then 'mal estado' else 'bien' end
        || case when rec.tracking = 'count' then ' (' || v_counted || ' de ' || rec.quantity || ')' else '' end
        || case when v_diff then ' · la entrega decía '
                  || case v_exp_status when 'missing' then 'falta' when 'damaged' then 'mal estado' else 'bien' end
                  || case when v_exp_count is not null then ' (' || v_exp_count || ')' else '' end
                else '' end
        || coalesce(' — ' || v_note, ''));
    end if;

    update public.site_implements
       set status = v_status, status_note = v_note, status_at = now(),
           last_counted = coalesce(v_counted, last_counted)
     where id = rec.id
       and (status is distinct from v_status or status_note is distinct from v_note
            or (v_counted is not null and last_counted is distinct from v_counted));
  end loop;

  if v_no_delivery then
    v_sev := private.sev_max(v_sev, 'orange');
    v_lines := array_prepend('El turno anterior no entregó el puesto', v_lines);
  end if;
  if p_kind = 'reception' and v_weapon then
    select exists (
      select 1 from public.documents d
      join public.document_types t on t.id = d.type_id
      where d.profile_id = v_uid and t.key = 'weapon_license' and d.expires_on >= current_date)
    into v_license;
    if not v_license then
      v_sev := 'red';
      v_lines := array_prepend('Recibió un arma sin licencia de portación vigente', v_lines);
    end if;
  end if;

  v_result := case when v_mismatch then 'mismatch' when v_issues then 'issues' else 'ok' end;
  update public.post_handovers set result = v_result, severity = v_sev where id = v_id;

  if v_sev is not null then
    v_title := case
      when v_license is false then 'Arma sin licencia vigente'
      when v_mismatch then 'El relevo no cuadra'
      when v_no_delivery then 'Relevo sin entrega'
      when p_kind = 'delivery' then 'Entrega con novedades'
      when p_kind = 'inventory' then 'Inventario con novedades'
      else 'Recepción con novedades' end;
    insert into public.alerts (company_id, site_id, post_id, guard_id, related_guard_id, source, source_id,
                               severity, title, detail)
    values (v_site.company_id, v_site.id, p_post_id, case when v_role = 'guard' then v_uid end, v_related,
            'handover', v_id, v_sev, v_title || ' · ' || v_post.name, array_to_string(v_lines, E'\n'));
  end if;

  perform set_config('app.in_handover', 'off', true);
  return query select v_id, v_result, v_sev, nullif(array_to_string(v_lines, E'\n'), '');
end $function$;

-- Igual que la publicada (cambiar de puesto); cambia solo de quién sale el candado del puesto.
-- barrera: quita líneas de public.rotate_post: la fila del puesto la toma su dueña nueva, private.posts_lock
CREATE OR REPLACE FUNCTION public.rotate_post(p_client_id uuid, p_from_post uuid, p_from_items jsonb, p_to_post uuid, p_to_items jsonb, p_orders_seen boolean DEFAULT false, p_shift_id uuid DEFAULT NULL::uuid, p_lat double precision DEFAULT NULL::double precision, p_lng double precision DEFAULT NULL::double precision, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_clock jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_to_client uuid;
  v_from_site uuid;
  v_to_site uuid;
  d record;
  v_delivery jsonb;  -- solo si entregó; `d` sin asignar no se puede leer, ni dentro de un `case` que no se cumple
  r record;
  v_delivered boolean := false;
begin
  if p_client_id is null or p_to_post is null then
    raise exception 'datos incompletos' using errcode = '22023';
  end if;
  if p_from_post is not distinct from p_to_post then
    raise exception 'elija un puesto distinto al suyo' using errcode = '22023';
  end if;
  v_to_client := md5(p_client_id::text || '|to')::uuid;
  perform private.posts_lock(array[p_from_post, p_to_post]);
  -- Ya se registró (reintento de la cola): devolver lo mismo.
  select h.id, h.result, h.severity into r from public.post_handovers h where h.client_id = v_to_client;
  if found then
    if (select actor_id from public.post_handovers where id = r.id) is distinct from v_uid then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    return jsonb_build_object('reception', jsonb_build_object('id', r.id, 'result', r.result, 'severity', r.severity),
                              'delivered', exists (select 1 from public.post_handovers where client_id = p_client_id));
  end if;
  select sp.site_id into v_to_site from public.site_posts sp where sp.id = p_to_post and sp.active;
  if v_to_site is null then raise exception 'puesto no encontrado' using errcode = '42501'; end if;
  if p_from_post is not null then
    select sp.site_id into v_from_site from public.site_posts sp where sp.id = p_from_post;
    if v_from_site is distinct from v_to_site then
      raise exception 'solo se cambia de puesto dentro del mismo sitio' using errcode = '22023';
    end if;
  end if;

  perform set_config('app.rotation', 'on', true);
  -- Entrega del puesto viejo, solo si todavía lo tiene.
  if p_from_post is not null and exists (select 1 from private.post_occupants(p_from_post) oc where oc.guard_id = v_uid) then
    select * into d from public.record_handover(p_client_id, p_from_post, 'delivery', coalesce(p_from_items, '[]'::jsonb),
                                                null, null, p_shift_id, false, p_lat, p_lng, p_happened_at, null, p_clock);
    v_delivered := true;
    v_delivery := jsonb_build_object('id', d.r_id, 'result', d.r_result, 'severity', d.r_severity, 'detail', d.r_detail);
  end if;
  select * into r from public.record_handover(v_to_client, p_to_post, 'reception', coalesce(p_to_items, '[]'::jsonb),
                                              null, null, p_shift_id, p_orders_seen, p_lat, p_lng, p_happened_at, null, p_clock);
  perform set_config('app.rotation', 'off', true);

  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  select gen_random_uuid(), sp.company_id, sp.site_id, p_to_post, v_uid, pr.full_name, 'Guarda', 'relevo',
         coalesce(pr.full_name, 'El guarda') || ' cambió de puesto: '
         || coalesce((select name from public.site_posts where id = p_from_post), 'sin puesto') || ' → ' || sp.name
         || case when p_from_post is not null and not v_delivered then ' (el puesto anterior ya lo tenía otro guarda)' else '' end,
         (select t.at from private.entry_at(p_happened_at, p_clock) t)
    from public.site_posts sp left join public.profiles pr on pr.id = v_uid
   where sp.id = p_to_post;

  return jsonb_build_object(
    'delivery', v_delivery,
    'reception', jsonb_build_object('id', r.r_id, 'result', r.r_result, 'severity', r.r_severity, 'detail', r.r_detail),
    'delivered', v_delivered);
end $function$;

-- Igual que la publicada (cerrar turno); cambia solo de quién sale el candado del puesto.
-- barrera: quita líneas de private.duty_end: la fila del puesto la toma su dueña nueva, private.posts_lock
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
  perform private.posts_lock(array[h.post_id]);
  select name into v_post from public.site_posts where id = h.post_id;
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

-- Igual que la publicada (el reloj del puesto vacío); cambia solo de quién sale el candado del puesto.
-- barrera: quita líneas de private.post_empty_check: la fila del puesto la toma su dueña nueva, private.posts_lock
create or replace function private.post_empty_check(p_post uuid) returns boolean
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
  if not private.posts_lock(array[p_post], false) then return false; end if;
  select sp.id, sp.site_id, st.company_id into p from public.site_posts sp join public.sites st on st.id = sp.site_id
   where sp.id = p_post;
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

-- La dueña de "esta cobertura terminó" (20261223073700) guarda además POR QUÉ, en `end_cause` del hecho `cover_ended`:
-- 'sin_sitio' = le quitaron o apagaron el sitio; nulo = lo demás. Lo lee private.cover_not_yours: que hoy no tenga la
-- asignación no prueba que se la quitaron (a quien mandan desde otro sitio nunca se la dieron). Gana un dato, así que
-- cambia de forma: se quita la de siete datos para que no queden dos.
alter table public.shift_events add column if not exists end_cause text check (end_cause in ('sin_sitio'));
drop function if exists private.cover_stand_down(uuid, text, text, timestamptz, uuid, text, text);
create or replace function private.cover_stand_down(p_event uuid, p_text text, p_via text, p_at timestamptz,
                                                    p_actor uuid, p_actor_name text, p_actor_role text, p_cause text default null)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  e public.shift_events%rowtype;
  v_site text;
  v_id uuid;
begin
  select * into e from public.shift_events where id = p_event and event = 'covered';
  if e.id is null then return false; end if;
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name,
                                   actor_role, reason, end_cause, ref_id, source_id)
  values (e.company_id, e.site_id, e.shift_id, e.guard_id, 'cover_ended', p_via, greatest(p_at, e.happened_at), p_actor,
          p_actor_name, p_actor_role, left(p_text, 500), p_cause, e.id, e.id)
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
revoke all on function private.cover_stand_down(uuid, text, text, timestamptz, uuid, text, text, text) from public, anon, authenticated;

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
      continue when not private.cover_stand_down(x.event_id, v_text, 'manual', clock_timestamp(), v_uid, v_actor, v_role, 'sin_sitio');
    else
      -- Solo la cobertura que todavía podía contar en el puesto (quien después recibió el puesto ya lo tuvo por su acta).
      select c.left_at into v_left from private.post_cover(x.post_id) c where c.event_id = x.event_id;
      continue when not found;
      v_left := greatest(coalesce(v_left, clock_timestamp()), x.arrived_at);
      v_text := x.name || ' dejó de cubrir ' || v_place || ' a las ' || private.hora(v_company, v_left) || ' sin haber recibido el puesto, y '
                || p_why || ': su cobertura terminó. Se le avisó que queda libre.';
      -- Quien dejó de cubrir es la persona, a la hora en que salió; quién le quitó el sitio queda aparte, en el registro.
      continue when not private.cover_stand_down(x.event_id, v_text, 'manual', v_left, x.user_id, x.name, x.role, 'sin_sitio');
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
  -- El candado del sitio (con sus puestos), el mismo de "Llegué", de mandar a cubrir y, por el puesto, el de quien recibe:
  -- lo que se cruza con esto pasa antes o después, nunca a medias.
  perform private.cover_lock(old.site_id);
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
--   · suena a monitoreo. A los supervisores (supervisors_at) solo si monitoreo no puede oír o al reabrirse ('reopen'): quien no
--     tiene sitio no tiene supervisor asignado, así que no hay paso a los supervisores por tiempo (Isaac, 25 dic);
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
  v_new boolean := false;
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

  -- Guarda que no está de turno. El tiempo de la administración corre desde que el SOS llegó (uno que salió tarde por falta de
  -- señal también le da esos minutos a monitoreo) o, si alguien dijo "voy" y no marcó llegada, desde que volvió a quedar sin nadie.
  v_admin_due := v_off and coalesce(e.reopened_at, e.created_at) <= now() - private.panic_off_duty_admin_after();
  -- ¿Ya le toca a los supervisores?
  if v_off and e.supervisors_at is null and p_reason in ('first', 'repeat', 'reopen', 'escalate')
     and (p_reason = 'reopen' or not private.panic_monitor_hears(e.company_id)) then
    update public.panic_events set supervisors_at = now() where id = e.id and supervisors_at is null
    returning supervisors_at into e.supervisors_at;
    v_new := true;
  end if;

  -- Primera ola: si ningún supervisor ni monitoreo tiene dónde recibir, o la empresa exige monitoreo y nadie
  -- está de turno, la administración entra desde el primer segundo. El de un guarda que no está de turno sube además
  -- cuando pasa su tiempo sin atender.
  if e.escalated_at is null
     and (v_admin_due and p_reason in ('first', 'repeat', 'escalate')
          or (p_reason in ('first', 'repeat') or (v_off and p_reason in ('reopen', 'escalate')))
             and (not exists (select 1 from private.panic_audience(e.id, 'first', 'cadena') a where private.can_hear(a.user_id))
                  or (not v_off
                      and coalesce((select c.monitoring_required from public.companies c where c.id = e.company_id), false)
                      and not exists (select 1 from public.panic_monitor_ids(e.company_id) m where m.on_duty)))) then
    update public.panic_events set escalated_at = now() where id = e.id and escalated_at is null
    returning escalated_at into e.escalated_at;
    v_admin_now := v_off;
    v_new := true;
    -- El caso de uno que se reabrió pasa a la administración en este momento, no antes.
    if v_off and e.reopen_count > 0 then
      perform private.panic_case_to_admin(e.id, case when v_admin_due then 'La ayuda no marcó llegada y nadie más lo atendió en '
        || extract(epoch from private.panic_off_duty_admin_after())::int / 60 || ' minutos.'
        else 'La ayuda no marcó llegada y no hay supervisores ni monitoreo conectados.' end);
    end if;
  end if;
  -- 'escalate' de un guarda que no está de turno lo pregunta el reloj en cada pasada: solo suena si hay alguien nuevo.
  if v_off and p_reason = 'escalate' and not v_new then return 0; end if;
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
    -- El que salió tarde por falta de señal: "llegó hasta ahora" solo si ya venía vencido cuando entró (sube apenas llega). Si se
    -- atrasó menos, ya sonó a alguien y nadie lo atendió: eso es lo que hay que decir, sin contar 2 minutos que no han pasado.
    v_body := coalesce(v_late, case
      when e.created_at >= e.happened_at + interval '2 minutes' and e.created_at > now() - interval '2 minutes'
      then 'Lo apretó a las ' || private.hora(e.company_id, e.happened_at) || ' y llegó hasta ahora. Abra la app.'
      when e.happened_at < e.created_at and e.created_at > now() - interval '2 minutes'
      then 'Lo apretó a las ' || private.hora(e.company_id, e.happened_at) || ' y nadie lo ha atendido. Abra la app.'
      when v_off then 'Nadie lo ha atendido y no hay nadie de monitoreo conectado. Abra la app.'
      else 'Nadie lo atendió en 2 minutos. Abra la app.' end);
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
-- Misma dueña (20261223064300). Lo nuevo: el guarda sin sitio. Va a supervisores y monitoreo, y a la administración solo si
-- ninguno de ellos tiene teléfono anotado (24 dic). Todos en la ola 1: el teléfono manda a la lista entera de una vez, así
-- que una "segunda ola" aquí no retrasaría nada.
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
    select p.id, 1
      from me join public.profiles p on p.company_id = me.company_id and p.role = 'supervisor'
     where me.off_duty
    union all
    -- La administración, solo si nadie de arriba tiene teléfono anotado: su alarma tiene su propio tiempo (private.panic_ring).
    select p.id, 1 from me join public.profiles p on p.company_id = me.company_id and p.role = 'company_admin'
     where me.off_duty and not exists (
       select 1 from public.profiles x
        where x.company_id = me.company_id and x.active and x.id <> p_sender and nullif(btrim(coalesce(x.phone, '')), '') is not null
          and (x.role = 'supervisor' or x.id in (select m.user_id from public.panic_monitor_ids(me.company_id) m)))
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
-- Misma función (20261218013700) y vence a la misma hora de siempre. Cambia a quién le pregunta si la persona sigue en un puesto de ese sitio: antes
-- miraba las actas por su cuenta; ahora le pregunta a private.guard_post_held, la misma del candado de arriba. Así el
-- reloj nunca intenta quitar una asignación que el candado va a rechazar (también espera a quien llegó a cubrir y no
-- ha recibido). Y toma primero los puestos del sitio y después la asignación, en el mismo orden que quien manda a cubrir
-- (el puesto y después la asignación): al revés se cruzaban (prueba dos_conexiones/orden_de_candados_por_parejas.sh). Si alguien
-- tiene tomado un puesto de ese sitio justo ahora, lo deja para el minuto siguiente.
-- barrera: quita líneas de private.temp_assign_tick: deja de leer private.post_occupants por su cuenta; "sigue en un puesto de ese sitio" lo responde private.guard_post_held, que además cuenta a quien cubre y ya llegó
create or replace function private.temp_assign_tick() returns integer
language plpgsql security definer set search_path = '' as $$
declare
  t record;
  v_n int := 0;
begin
  for t in select * from public.guard_temp_assignments a
            where a.ended_at is null and a.valid_until <= now()
            order by a.guard_id, a.site_id, a.id
  loop
    -- El candado del sitio, sin esperar: si alguien lo tiene, queda para el minuto siguiente.
    if not private.cover_lock(t.site_id, false) then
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
                      and o.valid_until > now()) then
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
-- barrera: quita líneas de public.save_site: la fila del sitio la toma su dueña, private.site_rows_lock; el id de un sitio nuevo se decide antes de guardar, para tomar su candado primero, y ya no se lee de vuelta
create or replace function public.save_site(p_site_id uuid, p_payload jsonb, p_submit boolean DEFAULT false)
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
  v_id uuid := coalesce(p_site_id, gen_random_uuid());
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

  -- El orden único: primero la fila del sitio (sin frenar las altas que solo la mencionan), después el candado del sitio. Es el
  -- mismo orden del apagado, que escribe la fila directo desde la app. Un sitio nuevo no tiene fila todavía: no espera a nadie.
  perform private.site_rows_lock(array[v_id]);
  perform private.sites_lock(array[v_id]);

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
    select * into v_site from public.sites where id = p_site_id;
    if not found then
      raise exception 'sitio no encontrado' using errcode = '42501';
    end if;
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
    insert into public.sites (id, company_id, client_id, name, lat, lng, radius_m, active, status, address,
                              proposed_by, submitted_at, approved_by, approved_at, proposed_client_name,
                              rounds_required, rounds_every_minutes, visitor_control,
                              survey, survey_at, survey_by)
    values (v_id, v_company, v_client, v_name, v_lat, v_lng, v_radius, v_status = 'approved', v_status,
            p_payload ->> 'address',
            case when v_admin then null else v_uid end,
            case when v_status = 'pending' then now() end,
            case when v_admin then v_uid end,
            case when v_admin then now() end,
            v_client_name, v_rounds, v_rounds_every, v_visitors,
            v_survey,
            case when v_survey <> '{}'::jsonb then now() end,
            case when v_survey <> '{}'::jsonb then v_uid end);
    if not v_admin then
      insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (v_uid, v_id, v_company);
    end if;
  else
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
      select * into v_post from public.site_posts where id = v_post_id and site_id = v_id;  -- ya tomado con el sitio (private.sites_lock)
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
create or replace function public.set_client_sites(p_client uuid, p_sites uuid[])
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
  perform private.site_rows_lock(array(select s.id from public.sites s where s.company_id = v_company and (s.client_id = p_client or s.id = any (coalesce(p_sites, '{}')))));
  update public.sites set client_id = null
   where client_id = p_client and not (id = any (coalesce(p_sites, '{}')));
  update public.sites set client_id = p_client, proposed_client_name = null
   where id = any (coalesce(p_sites, '{}')) and client_id is distinct from p_client;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'client_sites_set', v_name || ': ' || coalesce(cardinality(p_sites), 0) || ' sitios');
end $function$;

create or replace function public.set_sites_order(p_company uuid, p_sites uuid[])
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
  perform private.site_rows_lock(array(select s.id from public.sites s where s.company_id = p_company));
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
           -- Guarda que no está de turno: a quién y cuándo le toca lo decide private.panic_ring; si no hay nadie nuevo, no
           -- hace nada. Por eso aquí no hay ningún tiempo.
           private.panic_off_duty(pe)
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

-- ───────────────────────── 19. "Me voy" y "Llegué" dicen por qué ya no toca cubrir ─────────────────────────
-- Las dos terminan una cobertura, igual que "Recibir": se toman de a una, con el candado del sitio. Sin él, dos puertas cierran la
-- misma cobertura a la vez y a una persona le sale "duplicate key" (10 en 800 cruces).

-- Qué sitios toma una llegada: el sitio al que llega y el de cada puesto que la persona deja de cubrir, juntos y en orden.
create or replace function private.cover_arrive_lock(p_user uuid, p_shift uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform private.sites_lock(array(
    select k.site_id from private.my_covers(p_user) k where (p_shift is not null or exists (select 1 from private.cover_on_way(p_user))) and k.arrived_at is not null and k.post_id is distinct from private.shift_post(p_shift)
    union
    select sh.site_id from public.shifts sh where sh.id = p_shift
    union
    -- Sin turno (el latido): todos los sitios a los que va, porque puede haber llegado a cualquiera. Si no va a ninguno, nada.
    select w.site_id from private.cover_on_way(p_user) w where p_shift is null));
end $function$;
revoke all on function private.cover_arrive_lock(uuid, uuid) from public, anon, authenticated;

-- Qué hace ahora quien ya no cubre un puesto. ÚNICA dueña de esa frase; p_lost = el sitio ya no es suyo o está apagado.
create or replace function private.cover_what_now(p_user uuid, p_lost boolean) returns text
language sql stable security definer set search_path = ''
as $$
  select case
    when p.role = 'guard' then 'Llame a su supervisor para recibir nuevas instrucciones.'
    when p_lost then 'Llame a la administración para recibir nuevas instrucciones.'
    when p.role = 'supervisor' then 'Si el puesto necesita guarda, tóquelo en la alerta con "Voy a cubrir" o llame a la administración.'
    else 'Si el puesto necesita guarda, mande a alguien desde la alerta.' end
    from public.profiles p where p.id = p_user
$$;
revoke all on function private.cover_what_now(uuid, boolean) from public, anon, authenticated;

-- Por qué este turno ya no es de esta persona y qué hace ahora. ÚNICA dueña de esa frase (Isaac, 24 dic: que el mensaje diga
-- por qué y a quién llamar). Va de lo que manda hoy (el sitio apagado, ya no lo tiene asignado) a cómo terminó su cobertura.
create or replace function private.cover_not_yours(p_user uuid, p_shift uuid) returns text
language plpgsql stable security definer set search_path = ''
as $$
declare
  sh public.shifts%rowtype;
  st public.sites%rowtype;
  mine public.shift_events%rowtype;
  last public.shift_events%rowtype;
  fin public.shift_events%rowtype;
  v_role text := (select p.role::text from public.profiles p where p.id = p_user);
  v_place text;
  v_why text;
  v_lost boolean;  -- el sitio ya no es suyo o está apagado: volver a tocar "Voy a cubrir" no le va a servir
begin
  select * into sh from public.shifts where id = p_shift;
  select * into st from public.sites where id = sh.site_id;
  v_place := coalesce((select sp.name from public.site_posts sp where sp.id = private.shift_post(p_shift)), 'ese puesto') || ', ' || st.name;
  select e.* into mine from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = p_user
   order by e.happened_at desc limit 1;
  if mine.id is null then
    v_why := 'Nadie lo mandó a cubrirlo.';
  else
    select e.* into last from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift order by e.happened_at desc limit 1;
    select e.* into fin from public.shift_events e where e.event = 'cover_ended' and e.ref_id = mine.id limit 1;
    -- "Se lo quitaron" lo dice el hecho, no la falta de asignación: a quien mandaron desde otro sitio nunca se la dieron.
    v_lost := not st.active or coalesce(fin.end_cause = 'sin_sitio', false) and not case v_role
      when 'guard' then exists (select 1 from public.guard_sites g where g.guard_id = p_user and g.site_id = st.id and g.active)
      when 'supervisor' then exists (select 1 from public.supervisor_sites g where g.supervisor_id = p_user and g.site_id = st.id)
      else true end;
    v_why := case
      when not st.active then 'El sitio ' || st.name || ' fue desactivado: ya no hay que cubrir ' || v_place || '.'
      when v_lost then 'Usted ya no tiene asignado el sitio ' || st.name || ': ya no le toca cubrir ' || v_place || '.'
      when last.id <> mine.id and private.cover_open(last.id)
        then 'Ahora ' || v_place || ' le toca a ' || coalesce(last.covered_by_name, 'otra persona') || ': usted ya no tiene que ir.'
      when sh.cancelled and (fin.id is null or coalesce(sh.notes, '') not like 'Cobertura:%') then 'La administración canceló el turno de ' || v_place || ': ya no hay que cubrirlo.'
      when fin.actor_id = p_user then 'Usted dejó de cubrir ' || v_place || ' a las ' || private.hora(st.company_id, fin.happened_at) || '.'
      when fin.id is not null then 'Su cobertura de ' || v_place || ' terminó a las ' || private.hora(st.company_id, fin.happened_at) || ': ya no le toca ir.'
      else 'Ya no le toca cubrir ' || v_place || '.' end;
  end if;
  return 'Usted no está cubriendo este turno. ' || v_why || ' ' || private.cover_what_now(p_user, v_lost);
end $$;
revoke all on function private.cover_not_yours(uuid, uuid) from public, anon, authenticated;

-- "Me voy": la de siempre (20261222193700), con el mensaje que dice por qué.
create or replace function public.shift_cover_leave(p_shift uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_post uuid := private.shift_post(p_shift);
begin
  if not exists (select 1 from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = v_uid
                    and e.cover_kind in ('supervisor', 'admin')) then
    raise exception '%', private.cover_not_yours(v_uid, p_shift) using errcode = '42501';
  end if;
  perform private.cover_lock((select sh.site_id from public.shifts sh where sh.id = p_shift));
  perform private.cover_leave(v_uid, v_post, 'Tocó "Me voy".');
  return jsonb_build_object('ok', true, 'alone', not exists (select 1 from private.post_guards(v_post) g where g.counts));
end $$;
revoke all on function public.shift_cover_leave(uuid) from public, anon;
grant execute on function public.shift_cover_leave(uuid) to authenticated;

-- Marcar una llegada: las dos de siempre (20261223073700 y 20261223235500). Cambia solo de quién sale el candado y el mensaje.
-- barrera: quita líneas de private.cover_arrive_do: el candado del sitio lo toma private.cover_arrive_lock, que suma el sitio que la persona deja de cubrir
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
  if not p_holds_post then perform private.cover_arrive_lock(p_user, p_shift); end if;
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

-- "Llegué": la de siempre (20261223073700). Cambian solo los mensajes: cada rechazo dice por qué y qué hacer.
-- barrera: quita líneas de public.shift_cover_arrive: los mensajes de "no está cubriendo" y "turno cancelado" los da private.cover_not_yours, que dice por qué y qué hacer
create or replace function public.shift_cover_arrive(p_shift uuid, p_lat double precision, p_lng double precision, p_accuracy_m real DEFAULT NULL::real, p_is_mocked boolean DEFAULT NULL::boolean, p_ticket text DEFAULT NULL::text, p_entry jsonb DEFAULT NULL::jsonb, p_clock jsonb DEFAULT NULL::jsonb)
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
  -- A quien nunca mandaron a este turno se le contesta sin hacer esperar a nadie.
  if not exists (select 1 from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = v_uid) then
    raise exception '%', private.cover_not_yours(v_uid, p_shift) using errcode = '42501';
  end if;
  -- (PR 213) El candado del sitio ANTES de leer quién cubre: todo lo que se decide abajo (¿sigue yendo esta persona?, ¿la
  -- cambiaron?, ¿ya terminó?) se decide con él en la mano.
  perform private.cover_arrive_lock(v_uid, p_shift);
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
      raise exception '%', private.cover_not_yours(v_uid, p_shift) using errcode = '42501';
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
      raise exception '%', private.cover_not_yours(v_uid, p_shift) using errcode = '22023';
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
      'message', 'Su llegada de las ' || private.hora(v_site.company_id, v_at) || ' quedó registrada para la administración, pero ' || v_late || ': usted no está cubriendo el puesto. ' || private.cover_what_now(v_uid, not v_site.active));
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
revoke all on function public.shift_cover_arrive(uuid, double precision, double precision, real, boolean, text, jsonb, jsonb) from public, anon;
grant execute on function public.shift_cover_arrive(uuid, double precision, double precision, real, boolean, text, jsonb, jsonb) to authenticated;

-- ───────────────────────── 20. La fila de un sitio también tiene una sola dueña ─────────────────────────
-- K7 (docs/disenos/candado-del-puesto.md): en el modo que no frena a quien solo menciona el sitio (un SOS, una alerta, un turno) y
-- siempre por id. Nadie más toma filas de sites.
create or replace function private.site_rows_lock(p_sites uuid[]) returns void
 language plpgsql security definer set search_path to '' as $function$
begin
  perform 1 from public.sites s where s.id = any(p_sites) order by s.id for no key update;
end $function$;
revoke all on function private.site_rows_lock(uuid[]) from public, anon, authenticated;
-- Dos administradores deciden a la vez sobre la misma propuesta de sitio: qué decidió el primero.
create or replace function private.site_review_gone(p_site uuid) returns text
language sql stable security definer set search_path = '' as $$
  select case s.status when 'approved' then s.name || ' ya fue aprobado' || coalesce(' por ' || p.full_name, '') || '. No tiene que hacer nada más.'
                       when 'returned' then s.name || ' ya se le devolvió al supervisor para que lo corrija. Le saldrá aquí otra vez cuando lo envíe.'
                       else s.name || ' todavía es un borrador: el supervisor no lo ha enviado. Le saldrá aquí cuando lo envíe.' end
    from public.sites s left join public.profiles p on p.id = s.approved_by where s.id = p_site
$$;
revoke all on function private.site_review_gone(uuid) from public, anon, authenticated;
-- barrera: quita líneas de public.approve_site: la fila del sitio la toma su dueña nueva, private.site_rows_lock
create or replace function public.approve_site(p_site uuid, p_client uuid DEFAULT NULL::uuid, p_new_client_name text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v public.sites%rowtype;
  v_client uuid;
  v_name text;
begin
  perform private.site_rows_lock(array[p_site]);
  select * into v from public.sites where id = p_site;
  if not found or not private.is_admin_of(v.company_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v.status <> 'pending' then
    raise exception '%', private.site_review_gone(p_site) using errcode = '22023';
  end if;
  if not exists (select 1 from public.site_posts p where p.site_id = p_site and p.active) then
    raise exception 'el sitio necesita al menos un puesto' using errcode = '22023';
  end if;

  v_client := coalesce(p_client, v.client_id);
  if v_client is null then
    v_name := private.norm_text(coalesce(p_new_client_name, v.proposed_client_name));
    if v_name is not null then
      insert into public.clients (company_id, name) values (v.company_id, v_name) returning id into v_client;
    end if;
  end if;
  if v_client is not null and not exists (
       select 1 from public.clients c where c.id = v_client and c.company_id = v.company_id) then
    raise exception 'cliente inválido' using errcode = '22023';
  end if;

  update public.sites
     set status = 'approved', active = true,
         approved_by = (select auth.uid()), approved_at = now(),
         review_note = null, client_id = v_client,
         proposed_client_name = case when v_client is null then proposed_client_name end
   where id = p_site;

  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v.company_id, (select auth.uid()), 'site_approved', v.proposed_by, v.name);
end $function$;

-- barrera: quita líneas de public.return_site: la fila del sitio la toma su dueña nueva, private.site_rows_lock
create or replace function public.return_site(p_site uuid, p_note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v public.sites%rowtype;
begin
  perform private.site_rows_lock(array[p_site]);
  select * into v from public.sites where id = p_site;
  if not found or not private.is_admin_of(v.company_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v.status <> 'pending' then
    raise exception '%', private.site_review_gone(p_site) using errcode = '22023';
  end if;
  if private.norm_text(p_note) is null then
    raise exception 'escribe qué debe corregir el supervisor' using errcode = '22023';
  end if;
  update public.sites set status = 'returned', review_note = p_note where id = p_site;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v.company_id, (select auth.uid()), 'site_returned', v.proposed_by, v.name);
end $function$;

-- barrera: quita líneas de public.site_entry_qr_new: la fila del sitio la toma su dueña nueva, private.site_rows_lock
create or replace function public.site_entry_qr_new(p_site uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  s public.sites%rowtype;
  v_old boolean;
begin
  perform private.site_rows_lock(array[p_site]);
  select * into s from public.sites where id = p_site;
  if not found or not coalesce(private.is_admin_of(s.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if not private.site_without_gps(p_site) then
    raise exception 'Este sitio marca la llegada con GPS. El QR de la entrada es para sitios con "Guarda sin ubicación" apagada.' using errcode = '22023';
  end if;
  update private.site_entry_qr set replaced_at = clock_timestamp() where site_id = p_site and replaced_at is null;
  v_old := found;
  insert into private.site_entry_qr (company_id, site_id, code, created_by)
  values (s.company_id, p_site, private.patrol_new_code(), (select auth.uid()));
  insert into public.audit_log (company_id, actor, action, detail)
  values (s.company_id, (select auth.uid()), case when v_old then 'site_entry_qr_changed' else 'site_entry_qr_created' end, p_site::text || ' · ' || s.name);
  return public.site_entry_qr(p_site);
end $function$;

-- ───────────────────────── 21. Quien se queda porque no llegó su relevo ─────────────────────────
-- K9: el tramo se abre en un solo lugar y una sola vez. Antes lo abrían por su cuenta "Visto", la decisión y el reloj, y dos a la vez
-- daban "duplicate key".
create or replace function private.relief_stay_open(p_post uuid, p_wait boolean default true) returns public.shift_coverages
 language plpgsql security definer set search_path to '' as $function$
declare
  v public.shift_coverages%rowtype;
  v_site uuid;
  v_company uuid;
  c record;
begin
  select sp.site_id, s.company_id into v_site, v_company from public.site_posts sp join public.sites s on s.id = sp.site_id where sp.id = p_post;
  if v_site is null or not private.cover_lock(v_site, p_wait) then return null; end if;
  select * into v from public.shift_coverages where post_id = p_post and ended_at is null;
  if found then return v; end if;
  select * into c from private.relief_check(p_post);
  if c.guard_id is null then return null; end if;
  insert into public.shift_coverages (company_id, site_id, post_id, shift_id, covering_id, kind, missing_guard_id, missing_shift_id, started_at)
  values (v_company, v_site, p_post, c.shift_id, c.guard_id, 'stayed', c.next_guard_id, c.next_shift_id, c.ends_at)
  returning * into v;
  return v;
end $function$;
revoke all on function private.relief_stay_open(uuid, boolean) from public, anon, authenticated;
-- "El relevo no llegó" y ya no hay nada pendiente: qué pasó y qué sigue. Lo usan "Visto" y la decisión.
create or replace function private.relief_gone(p_post uuid) returns text
language sql stable security definer set search_path to '' as $$
  -- Dice quién está ahora, no cómo llegó: vale igual si el relevo recibió o si a quien estaba le alargaron el turno.
  select coalesce('Ese aviso ya se cerró: ' ||
    (select string_agg(p.full_name, ' y ' order by g.since) || case when count(*) > 1 then ' están en ' else ' está en ' end
       from private.post_guards(sp.id) g join public.profiles p on p.id = g.guard_id where g.counts) || sp.name || '. No tiene que hacer nada más.',
    'El relevo de ' || sp.name || ' ya se cerró y en este momento nadie tiene el puesto. Mire la alerta de ese puesto para mandar a alguien.')
    from public.site_posts sp where sp.id = p_post
$$;
revoke all on function private.relief_gone(uuid) from public, anon, authenticated;
-- barrera: quita líneas de public.relief_ack: abrir el tramo de quien se quedó lo hace su dueña nueva, private.relief_stay_open
create or replace function public.relief_ack(p_post uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_site uuid;
  v_company uuid;
  v_open public.shift_coverages%rowtype;
  v_name text;
  v_post text;
begin
  select sp.site_id, s.company_id, sp.name into v_site, v_company, v_post
    from public.site_posts sp join public.sites s on s.id = sp.site_id where sp.id = p_post;
  if v_site is null or not coalesce(private.is_admin_of(v_company)
       or (private.user_role() = 'supervisor' and private.sees_site(v_site)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_open := private.relief_stay_open(p_post);
  if v_open.id is null then
    raise exception '%', private.relief_gone(p_post) using errcode = '22023';
  end if;
  if v_open.acked_by is not null then
    return jsonb_build_object('acked', true, 'already', true);
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  update public.shift_coverages set acked_by = v_uid, acked_at = now() where id = v_open.id;
  insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at)
  values (gen_random_uuid(), v_company, v_site, p_post, v_uid, 'relevo',
          'Relevo no llegó · ' || coalesce(v_name, 'Supervisor') || ' vio el aviso (' || v_post || ').', now());
  perform private.push_enqueue(v_open.covering_id, v_company, 'relief_ack', 'Su supervisor ya vio el aviso',
    coalesce(v_name, 'Su supervisor') || ' está resolviendo el relevo. No deje el puesto.',
    'relief:' || coalesce(v_open.shift_id, v_open.id)::text || ':ack',
    jsonb_build_object('site_id', v_site, 'post_id', p_post), interval '2 hours');
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_company, v_uid, 'relief_acked', v_open.covering_id, p_post::text);
  return jsonb_build_object('acked', true);
end $function$;

-- barrera: quita líneas de public.relief_decide: abrir el tramo de quien se quedó lo hace su dueña nueva, private.relief_stay_open
create or replace function public.relief_decide(p_post uuid, p_mode text, p_note text DEFAULT NULL::text, p_replace boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_site uuid;
  v_company uuid;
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
  v_open := private.relief_stay_open(p_post);
  if v_open.id is null then
    raise exception '%', private.relief_gone(p_post) using errcode = '22023';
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

-- barrera: quita líneas de private.relief_tick: abrir el tramo de quien se quedó lo hace su dueña nueva, private.relief_stay_open
create or replace function private.relief_tick()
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
        if not exists (select 1 from public.shift_coverages x where x.post_id = p.id and x.ended_at is null) then
          -- Si alguien está tocando ese sitio (quizá el relevo, recibiendo), se mira en la siguiente pasada.
          v_open := private.relief_stay_open(p.id, false);
          if v_open.id is null then continue; end if;
          v_cov := v_cov + 1;
        end if;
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
end $function$;

-- ───────────────────────── 22. Los demás que cambian quién tiene un puesto o quién lo cubre, con el candado en la mano ─────────────────────────
-- K8. Desactivar a una persona, los relojes que liberan un puesto o terminan una cobertura, y las llegadas que marca solo el teléfono.
create or replace function private.close_duty_on_deactivation(p_guard uuid, p_actor uuid, p_at timestamp with time zone)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  -- Todos sus puestos de una vez y antes de escribir (private.posts_lock, K1): pedir el segundo después de haber cerrado el primero
  -- se interbloqueaba con quien lo estaba recibiendo, porque la alerta del primero ya tenía tomada la numeración de casos.
  perform private.posts_lock(array(
    select l.post_id
      from (select distinct on (h.site_id) h.id, h.site_id, h.post_id, h.kind
              from public.post_handovers h
             where h.actor_id = p_guard and h.created_at > now() - interval '15 days' and h.kind in ('reception', 'delivery')
             order by h.site_id, h.created_at desc, h.id desc) l
     where l.kind = 'reception'));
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
end $function$;

create or replace function private.cover_left_check(p_post uuid) returns integer
 language plpgsql security definer set search_path to '' as $function$
declare v_site uuid;
begin
  if not exists (select 1 from private.post_cover(p_post) x where x.gone_at <= now() - interval '30 minutes') then return 0; end if;
  -- Quien termina una cobertura tiene el candado (K2). Es un reloj: si alguien está tocando ese sitio, se mira en la siguiente pasada (K5).
  select sp.site_id into v_site from public.site_posts sp where sp.id = p_post;
  if not private.cover_lock(v_site, false) then return 0; end if;
  return coalesce((select sum(private.cover_leave(c.user_id, p_post, 'No volvió al sitio.'))::int
                     from (select distinct x.user_id from private.post_cover(p_post) x where x.gone_at <= now() - interval '30 minutes') c), 0);
end $function$;

create or replace function private.post_release_tick()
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
      -- Es quien decide que ya no lo tiene: con el puesto en la mano y volviendo a mirar (K1). Si alguien lo está tocando, en la siguiente pasada (K5).
      continue when not private.posts_lock(array[p.id], false);
      continue when not exists (select 1 from private.post_guards(p.id) pg
                                 where pg.reception_id = o.reception_id and pg.stale and pg.gone_since is not null and pg.gone_since <= now() - interval '30 minutes');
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
end $function$;

create or replace function private.cover_beat_store(p_user uuid, p_at timestamp with time zone, p_lat double precision, p_lng double precision, p_accuracy_m real, p_is_mocked boolean, p_by_phone boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_s public.sites%rowtype;
  v_at timestamptz := least(private.device_time(p_at), now());
  v_arrived boolean;
  v_dist real;
  v_inside boolean;
  k record;
begin
  -- Llegar cambia quién cubre: los candados de una vez y antes de escribir nada (private.cover_arrive_lock).
  perform private.cover_arrive_lock(p_user, null);
  v_arrived := p_at is not null and private.cover_auto_arrive(p_user, v_at, p_lat, p_lng, p_accuracy_m, p_is_mocked, p_by_phone);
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
end $function$;

create or replace function private.guard_beat_store(p_uid uuid, p_id uuid, p_at timestamp with time zone, p_lat double precision, p_lng double precision, p_accuracy_m real, p_battery integer, p_charging boolean, p_perms jsonb, p_is_mocked boolean, p_phone_key uuid, p_app_build text, p_slept_from timestamp with time zone, p_phone_model text, p_android text, p_power jsonb)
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

  -- Llegar cambia quién cubre: los candados de una vez y antes de escribir nada (private.cover_arrive_lock). La revisión del
  -- teléfono, que va enseguida, ya puede crear una alerta.
  perform private.cover_arrive_lock(p_uid, null);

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

-- "Recibir" sin haber tocado "Llegué" es la llegada: se marca donde se recibe, no donde también pasa el inicio de turno.
-- barrera: quita líneas de private.cover_release: "recibirlo es su llegada" pasa a private.cover_release_from_handover, que corre al recibir
create or replace function private.cover_release(p_guard uuid, p_site uuid, p_ref uuid)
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

create or replace function private.cover_release_from_handover()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if new.kind = 'reception' and new.actor_id is not null then
    -- Lo mandaron a cubrir este puesto y lo recibe sin haber tocado "Llegué": recibirlo es su llegada, a la hora del toque.
    -- Va aquí y no en private.cover_release porque solo le pasa a quien recibe, que ya tiene tomada la fila del puesto.
    if exists (select 1 from public.profiles p where p.id = new.actor_id and p.role::text = 'guard') then
      perform private.cover_arrive_do(new.actor_id, o.shift_id, o.event_id, null, false, false,
                                      greatest(coalesce(new.happened_at, new.created_at), e.happened_at), 'post', true)
         from private.post_on_way(new.site_id, new.post_id) o join public.shift_events e on e.id = o.event_id where o.user_id = new.actor_id;
    end if;
    perform private.cover_release(new.actor_id, new.site_id, new.id);
  end if;
  return null;
exception when others then
  perform private.server_error('cover_release_from_handover', sqlerrm);
  return null;
end $function$;

create or replace function public.site_cover_open(p_site uuid, p_covered_by uuid, p_until timestamp with time zone, p_note text, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone, p_post uuid DEFAULT NULL::uuid, p_replace boolean DEFAULT false)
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
       and a.cover_state is distinct from 'cubierto' and private.case_needs_guard(a)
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
end $function$;

-- ───────────────────────── 23. A un guarda que ya no tiene el sitio: qué pasó y qué sigue ─────────────────────────
-- Lo usan "Recibir" y el inicio de turno.
create or replace function private.site_not_yours(p_user uuid, p_site uuid) returns text
language sql stable security definer set search_path = '' as $$
  select case
    when not exists (select 1 from public.guard_sites g where g.guard_id = p_user and g.site_id = p_site) then 'Este sitio no está entre los suyos.'
    when not s.active then 'El sitio ' || s.name || ' fue desactivado.'
    else 'Usted ya no tiene asignado el sitio ' || s.name || '.' end
    || ' ' || private.cover_what_now(p_user, true)
    from public.sites s where s.id = p_site
$$;
revoke all on function private.site_not_yours(uuid, uuid) from public, anon, authenticated;
create or replace function private.register_verification_do(p_site_id uuid, p_device_id uuid, p_kind text, p_method text, p_face_score real, p_matched_guard_id uuid, p_lat double precision, p_lng double precision, p_fallback_reason text, p_photo_path text, p_proof text, p_client_id uuid, p_at timestamp with time zone, p_offline boolean)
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
    raise exception '%', coalesce(private.site_not_yours(v_uid, p_site_id), 'Este sitio ya no existe. Llame a su supervisor.') using errcode = '42501';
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

-- ───────────────────────── 24. "Abrir caso": primero la alerta, después el número ─────────────────────────
-- K11: toma la alerta al leerla (paso 5 del orden) y después pide el número (paso 6). Quien llega segundo recibe el número verdadero y
-- lee quién lo abrió.
create or replace function public.alert_case_open(p_alert uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts;
  v_role text := private.user_role();
  v_no int;
  v_by record;
begin
  if v_role not in ('company_admin', 'super_admin', 'supervisor', 'monitoreo') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into a from public.alerts where id = p_alert for no key update;
  if not found then raise exception 'no existe' using errcode = '22023'; end if;
  if not (v_role = 'super_admin'
       or (v_role = 'company_admin' and a.company_id = private.user_company())
       or (v_role = 'monitoreo' and a.company_id = private.monitor_company())
       or (v_role = 'supervisor' and private.sees_site(a.site_id))) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_no is null then
    v_no := private.next_case_no(a.company_id);
    update public.alerts set case_no = v_no where id = a.id;
    insert into public.audit_log (company_id, actor, action, detail)
    values (a.company_id, auth.uid(), 'alert_open_case', 'Caso #' || v_no || ' · ' || coalesce(a.title, ''));
    return jsonb_build_object('case_no', v_no, 'already', false, 'message', 'Se abrió el caso #' || v_no || '.');
  end if;
  -- Quién lo abrió: con este botón (audit_log), al pasarlo al administrador o al cerrarlo con falta. Si no, nació con número.
  select x.who, x.at into v_by
    from (select p.full_name as who, l.at from public.audit_log l left join public.profiles p on p.id = l.actor
           where l.company_id = a.company_id and l.action = 'alert_open_case' and l.detail like 'Caso #' || a.case_no || ' · %'
          union all
          select a.escalated_name, a.escalated_at where a.escalated_at is not null and not coalesce(a.escalated_auto, false)
          union all
          select a.closed_name, a.closed_at where a.closed_at is not null) x
   order by x.at limit 1;
  return jsonb_build_object('case_no', a.case_no, 'already', true, 'message',
    'El caso #' || a.case_no || ' ya estaba abierto' ||
    case when v_by.who is null or v_by.who = 'Sistema' then ': lo abrió el sistema.'
         else ': lo abrió ' || v_by.who || ' a las ' || private.hora(a.company_id, v_by.at) || '.' end ||
    ' No se creó otro: siga en este mismo caso.');
end $$;
revoke all on function public.alert_case_open(uuid) from public, anon;
grant execute on function public.alert_case_open(uuid) to authenticated;
-- La app y el APK anteriores esperan solo el número.
-- barrera: quita líneas de public.alert_open_case: el trabajo lo hace public.alert_case_open; esta queda para las apps ya instaladas y devuelve solo el número
create or replace function public.alert_open_case(p_alert uuid) returns int
language sql security definer set search_path = '' as $$ select (public.alert_case_open(p_alert) ->> 'case_no')::int $$;
