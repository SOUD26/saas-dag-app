-- Entra quien tiene turno (reglas base 1, 3, 4, 6, 27 y 33). Diseño: docs/disenos/entra-quien-tiene-turno.md.
-- Quién puede recibir un puesto o iniciar turno lo decide una sola función, private.post_entry, con el turno que la persona tenía a la hora del toque.
-- barrera: quita líneas de private.cover_temp_assign: dar la entrada temporal a un sitio pasa a private.site_access_give, que también usa quien recibe.
-- barrera: quita líneas de private.submit_handover_do: si puede recibir lo decide private.post_entry; aquí se volvía a contar por puesto lleno y por sitio asignado.
-- barrera: quita líneas de private.register_verification_do: si puede iniciar turno lo decide private.post_entry; aquí solo se miraba el sitio asignado.
-- barrera: quita líneas de private.handover_displace: en cada puesto hay una persona; ya no cuenta cupos para saber a quién saca el que recibe.
-- barrera: quita líneas de private.post_taken_after: ya no lee cuántos caben en el puesto: es uno.
-- barrera: quita líneas de private.post_stay_over: si quien lo sacó había recibido antes, su estancia no empieza antes de su propio toque: la hora es la mayor de las dos.
-- barrera: quita líneas de public.shift_clock_review: cuál es la llegada del turno lo dice private.shift_facts; aquí se volvía a buscar.
-- barrera: quita líneas de private.shift_facts: qué anotación sin turno es de este turno lo dice private.shift_unnamed.

-- Las tablas nacen y cambian al final, tomadas poco rato: lo que las lee se escribe antes, sin que la base las busque todavía.
set local check_function_bodies = off;

create function private.shift_was_write() returns trigger language plpgsql security definer set search_path to '' as $f$
begin
  insert into private.shift_was (shift_id, guard_id, site_id, post_id, starts_at, ends_at, cancelled, until_at)
  values (old.id, old.guard_id, old.site_id, old.post_id, old.starts_at, old.ends_at, old.cancelled, clock_timestamp());
  return null;
end $f$;

-- Lo que una persona tiene asignado en un puesto, como estaba a esa hora: sus turnos y los envíos a cubrir. No decide si puede entrar.
create function private.guard_slots(p_guard uuid, p_at timestamptz)
returns table (post_id uuid, site_id uuid, shift_id uuid, cover_event uuid, starts_at timestamptz, ends_at timestamptz, over boolean)
language sql stable security definer set search_path to '' as $f$
  with k as materialized (
    select s.id from public.shifts s where s.guard_id = p_guard and s.ends_at > p_at - interval '1 day'
    union select w.shift_id from private.shift_was w where w.guard_id = p_guard and w.until_at > p_at)
  select v.post_id, v.site_id, s.id, null::uuid, v.starts_at, v.ends_at, false
    from k join public.shifts s on s.id = k.id
    cross join lateral (
      select x.* from (
        select w.guard_id, w.site_id, w.post_id, w.starts_at, w.ends_at, w.cancelled, w.until_at as u from private.shift_was w where w.shift_id = s.id and w.until_at > p_at
        union all select s.guard_id, s.site_id, s.post_id, s.starts_at, s.ends_at, s.cancelled, 'infinity') x order by x.u limit 1) v
   where v.guard_id = p_guard and not v.cancelled and not s.is_cover
  union all
  select private.shift_post(sh.id), sh.site_id, sh.id, e.id, e.happened_at, sh.ends_at,
         not private.cover_open(e.id) and exists (select 1 from public.shift_events f where f.ref_id = e.id and f.event = 'cover_ended' and f.happened_at <= p_at
                 union all select 1 from public.shift_events n where n.event = 'covered' and n.shift_id = e.shift_id and n.happened_at > e.happened_at and n.happened_at <= p_at)
    from public.shift_events e join public.shifts sh on sh.id = e.shift_id
   where e.event = 'covered' and e.covered_by = p_guard and e.happened_at <= p_at and sh.ends_at > p_at - interval '1 day'
     and (sh.is_cover or not sh.cancelled)
$f$;

-- Quién tenía el puesto a esa hora: la estancia ya guarda la hora del toque.
create function private.post_held_at(p_post uuid, p_at timestamptz)
returns table (guard_id uuid, since timestamptz, signed boolean)
language sql stable security definer set search_path to '' as $f$
  select s.guard_id, s.since, s.reception_id is not null
    from public.post_stays s
   where s.post_id = p_post and s.since <= p_at and (s.ended_at is null or s.ended_at > p_at)
     and not exists (select 1 from private.post_people(p_post) g where s.ended_at is null and g.guard_id = s.guard_id
                        and (g.reception_id is not distinct from s.reception_id) and not g.counts and coalesce(g.gone_at, g.gone_since, p_at) <= p_at)
   order by s.since desc limit 1
$f$;


-- Lo que dijo un teléfono sin poder comprobarse nunca es anterior a lo último suyo que sí se comprobó: las actas salen en fila.
create or replace function private.note_judged(p_ref uuid, p_at timestamptz) returns timestamptz language sql stable security definer set search_path to '' as $f$
  select coalesce((select greatest(h.at, (select max(coalesce(b.happened_at, b.created_at)) from public.post_handovers b
                                           where b.actor_id = r.person_id and b.client_id is distinct from p_ref and b.created_at <= r.arrived_at
                                             and not exists (select 1 from private.note_receipts q where q.ref_id = b.client_id)))
                     from private.note_receipts r cross join lateral private.note_hour(r.said_at, r.clock, null, r.arrived_at) h
                    where r.ref_id = p_ref order by r.arrived_at limit 1), p_at)
$f$;

-- Entrega quien lo tuvo: recibió, o llegó a cubrirlo. También si ya lo sacaron, y si su acta entra tarde.
create function private.can_deliver(p_guard uuid, p_post uuid) returns boolean language sql stable security definer set search_path to '' as $f$
  select exists (select 1 from public.post_stays s where s.guard_id = p_guard and s.post_id = p_post)
$f$;

-- La ÚNICA respuesta a "¿qué puesto puede recibir esta persona, y desde qué hora?".
create function private.post_entry(p_guard uuid, p_site uuid, p_at timestamptz default now())
returns table (post_id uuid, shift_id uuid, cover_event uuid, from_at timestamptz, until_at timestamptz, ok boolean, code text, say text)
language plpgsql stable security definer set search_path to '' as $f$
declare
  k record; h record; v_co uuid; v_margin constant interval := interval '30 minutes'; v_busy timestamptz; v_t0 timestamptz; v_n int := 0; v_site text; v_post text; v_who text;
  c_call constant text := ' Por favor llame a su supervisor.';
begin
  select s.company_id, s.name into v_co, v_site from public.sites s where s.id = p_site;
  -- El que ya tiene sigue siendo suyo. Si a esa hora tiene un turno ahí (el segundo de un turno doble), lo que toque es de ese turno.
  for k in select s.post_id as p, t.shift_id as t from public.post_stays s
             left join lateral (select g.shift_id from private.guard_slots(p_guard, p_at) g
                                 where g.post_id = s.post_id and not g.over and g.ends_at > p_at and private.arrival_from(g.starts_at) <= p_at
                                 order by (g.cover_event is null) desc, g.starts_at limit 1) t on true
            where s.guard_id = p_guard and s.site_id = p_site and s.ended_at is null and s.reception_id is not null loop
    return query select k.p, k.t, null::uuid, p_at, 'infinity'::timestamptz, true, 'yours', null::text; v_n := v_n + 1;
  end loop;
  for k in
    select distinct on (g.post_id) g.*, sp.name from private.guard_slots(p_guard, p_at) g join public.site_posts sp on sp.id = g.post_id and sp.active
     where g.site_id = p_site and g.ends_at > p_at
       and not exists (select 1 from public.post_stays s where s.guard_id = p_guard and s.post_id = g.post_id and s.ended_at is null and s.reception_id is not null)
     order by g.post_id, g.over, (g.cover_event is null), g.starts_at
  loop
    v_n := v_n + 1; v_post := k.name; post_id := k.post_id; shift_id := k.shift_id; cover_event := k.cover_event;
    until_at := k.ends_at; v_t0 := greatest(k.starts_at, p_at);
    select * into h from private.post_held_at(k.post_id, p_at) x where x.guard_id <> p_guard;
    select p.full_name into v_who from public.profiles p where p.id = h.guard_id;
    if h.guard_id is null then                                   -- vacío: 2 horas antes, o antes si el supervisor dijo que sí
      from_at := case when k.cover_event is not null then k.starts_at else
        private.arrival_from(k.starts_at) end;
      code := 'early'; say := 'Su turno en ' || v_post || ' empieza a ' || private.when_text(v_co, k.starts_at, p_at) || '. Puede recibir desde ' || private.when_text(v_co, from_at, p_at) || '. Si lo necesitan antes, llame a su supervisor.';
    elsif k.over then                                            -- "Ya no vaya", y otro ya lo tiene
      from_at := null; code := 'not_needed'; say := 'Ya no vaya: ' || v_who || ' ya tiene ' || v_post || '. Llame a su supervisor para nuevas instrucciones.';
    else
      -- Ocupado: sale quien no tiene horario cuando empieza el de quien llega, o quien cubría y no firmó el acta.
      select max(g.ends_at) into v_busy from private.guard_slots(h.guard_id, p_at) g
       where h.signed and g.post_id = k.post_id and g.starts_at <= v_t0 and g.ends_at > v_t0;
      from_at := coalesce(v_busy, case when k.cover_event is null then k.starts_at - v_margin else k.starts_at end);
      if v_busy >= k.ends_at then from_at := null; end if;
      code := case when v_busy is null then 'early_relief' else 'busy' end;
      say := v_who || ' tiene ' || v_post || case when from_at is null then ' hasta ' || private.when_text(v_co, v_busy, p_at) || '.' || c_call
               else '. Usted puede recibir desde ' || private.when_text(v_co, from_at, p_at) || '.' || case when v_busy is not null then ' Si hace falta antes, llame a su supervisor.' else '' end end;
    end if;
    ok := coalesce(p_at >= from_at and p_at < until_at, false);
    if ok then code := 'ok'; say := null; end if;
    return next;
  end loop;
  if v_n > 0 then return; end if;
  -- Nada que recibir aquí: se dice el turno que terminó hoy, o que no tiene.
  post_id := null; shift_id := null; cover_event := null; from_at := null; until_at := null; ok := false; code := 'none';
  select sp.name, g.ends_at into k from private.guard_slots(p_guard, p_at) g join public.site_posts sp on sp.id = g.post_id
   where g.site_id = p_site and g.ends_at <= p_at order by g.ends_at desc limit 1;
  say := case when k.name is not null then 'Su turno en ' || k.name || ' terminó a ' || private.when_text(v_co, k.ends_at, p_at) || '.' else 'No tiene turnos asignados en ' || v_site || '.' end || c_call;
  return next;
end $f$;

create function private.when_text(p_co uuid, p_t timestamptz, p_at timestamptz) returns text language sql stable security definer set search_path to '' as $f$
  select case when extract(hour from p_t at time zone z) in (1, 13) then 'la ' else 'las ' end || private.hora(p_co, (p_t at time zone z)::time) || case (p_t at time zone z)::date - (p_at at time zone z)::date when 0 then '' when 1 then ' de mañana' when -1 then ' de ayer'
              else ' del ' || to_char(p_t at time zone z, 'DD/MM') end from (select private.photo_tz() as z) q
$f$;

-- La puerta: la llaman recibir e iniciar turno. Deja pasar y dice de qué turno es, o explica por qué no.
create function private.entry_gate(p_guard uuid, p_site uuid, p_post uuid, p_at timestamptz) returns uuid language plpgsql stable security definer set search_path to '' as $f$
declare e record;
begin
  select * into e from private.post_entry(p_guard, p_site, p_at) x where p_post is null or x.post_id = p_post order by x.ok desc, x.from_at nulls last limit 1;
  -- El hecho se anota en su turno solo si hoy sigue siendo suyo: si ya es de otro, quedaría como llegada de ese otro.
  if e.ok then return (select x.id from public.shifts x where x.id = e.shift_id and x.guard_id = p_guard); end if;
  if e.say is null then
    select 'Su turno es en ' || sp.name || ', no en ' || (select q.name from public.site_posts q where q.id = p_post) || '. Si debe estar aquí, llame a su supervisor.' into e.say
      from private.post_entry(p_guard, p_site, p_at) x join public.site_posts sp on sp.id = x.post_id limit 1;
  end if;
  raise exception '%', coalesce(e.say, (select x.say from private.post_entry(p_guard, p_site, p_at) x limit 1)) using errcode = '42501';
end $f$;

-- ===== Un turno o un envío dan entrada al sitio =====
create function private.site_access_give(p_guard uuid, p_site uuid, p_post uuid, p_company uuid, p_shift uuid, p_event uuid, p_until timestamptz, p_by uuid, p_role text) returns void language plpgsql security definer set search_path to '' as $f$
declare gs public.guard_sites%rowtype;
begin
  select * into gs from public.guard_sites where guard_id = p_guard and site_id = p_site;
  if gs.active and not gs.temp then return; end if;   -- ya está asignado de verdad
  perform set_config('app.temp_assign', 'on', true);
  insert into public.guard_sites as g (guard_id, site_id, company_id, active, post_id, temp) values (p_guard, p_site, p_company, true, p_post, true)
  on conflict (guard_id, site_id) do update set active = true, temp = true, post_id = coalesce(excluded.post_id, g.post_id);
  perform set_config('app.temp_assign', 'off', true);
  if exists (select 1 from public.guard_temp_assignments t where t.shift_id = p_shift and t.guard_id = p_guard and t.ended_at is null and t.cover_event_id is not distinct from p_event) then
    update public.guard_temp_assignments t set valid_until = greatest(t.valid_until, p_until + interval '2 hours') where t.shift_id = p_shift and t.guard_id = p_guard and t.ended_at is null;
  else
    insert into public.guard_temp_assignments (company_id, site_id, guard_id, shift_id, cover_event_id, assigned_by, assigned_by_name, assigned_by_role, assigned_at, valid_until, was_active)
    values (p_company, p_site, p_guard, p_shift, p_event, p_by, (select full_name from public.profiles where id = p_by), p_role, now(), p_until + interval '2 hours', coalesce(gs.active, false));
  end if;
end $f$;

create or replace function private.cover_temp_assign() returns trigger language plpgsql security definer set search_path to '' as $f$
begin
  if new.event = 'covered' and new.cover_kind = 'guard' and new.covered_by is not null and new.shift_id is not null then
    perform private.site_access_give(new.covered_by, sh.site_id, sh.post_id, sh.company_id, sh.id, new.id, sh.ends_at, new.actor_id, new.actor_role) from public.shifts sh where sh.id = new.shift_id;
  end if;
  return null;
end $f$;

CREATE OR REPLACE FUNCTION private.submit_handover_do(p_post_id uuid, p_kind text, p_items jsonb, p_note text, p_device_id uuid, p_shift_id uuid, p_orders_seen boolean, p_lat double precision, p_lng double precision, p_client_id uuid, p_at timestamp with time zone, p_offline boolean)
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
  v_last record;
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
  v_kind text;
  v_result text;
  v_judged timestamptz;
begin
  if p_kind is null or p_kind not in ('delivery', 'reception', 'inventory') then
    raise exception 'tipo de acta inválido' using errcode = '22023';
  end if;
  -- Un acta a la vez por puesto.
  perform private.post_move_lock(v_uid, array[p_post_id]);
  select * into v_post from public.site_posts where id = p_post_id and active;
  if not found then
    raise exception 'puesto no encontrado' using errcode = '42501';
  end if;
  select * into v_site from public.sites where id = v_post.site_id;

  if p_kind in ('delivery', 'reception') then
    if v_role is distinct from 'guard' or not v_site.active then
      raise exception '%', private.site_not_yours(v_uid, v_site.id) using errcode = '42501';
    end if;
    -- Quién puede recibir lo decide private.post_entry. Quién puede entregar, private.can_deliver.
    if p_kind = 'reception' then
      p_shift_id := private.entry_gate(v_uid, v_site.id, p_post_id, private.note_judged(p_client_id, coalesce(p_at, now())));
    end if;
  elsif not coalesce(private.is_admin_of(v_site.company_id)
                     or (v_role = 'supervisor' and private.sees_site(v_site.id)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = v_site.id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;
  if p_kind = 'delivery' then
    if not private.can_deliver(v_uid, p_post_id) then
      raise exception '%', 'Usted no ha recibido ' || v_post.name || ', así que no puede entregarlo. Por favor llame a su supervisor.' using errcode = '42501';
    end if;
    p_shift_id := (select h.shift_id from public.post_handovers h join public.shifts x on x.id = h.shift_id and x.guard_id = v_uid
                    where h.post_id = p_post_id and h.actor_id = v_uid and h.kind = 'reception' order by h.created_at desc limit 1);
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
  if p_kind = 'reception' then
    v_judged := private.note_judged(p_client_id, coalesce(p_at, clock_timestamp()));
    -- A quién releva, y si le entregó, lo dice quién está y quién fue el último, no el último papel que entró: la entrega de quien ya no lo tenía no cuenta.
    select 'holds' as why, g.guard_id, g.since as at, null::uuid as ref, g.outside and not g.counts as gone into v_last from private.post_people(p_post_id) g where g.reception_id is not null;
    if not found then
      select l.why, l.guard_id, l.at, l.ref, false as gone into v_last from (select true as covers union all select false) c cross join lateral private.post_last_out(p_post_id, c.covers) l
       where l.why <> 'cover' order by c.covers desc limit 1;  -- quien cubrió y se fue sin firmar no debe una entrega: cuenta el de antes
    end if;
    -- Si otro ya lo recibió después, esta acta entró tarde y no releva a nadie.
    if not exists (select 1 from private.post_taken_after(p_post_id, v_uid, v_judged)) then
      v_no_delivery := coalesce(v_last.why <> 'delivered' and v_last.guard_id <> v_uid and (v_last.gone or not private.moved_from_post(v_last.guard_id, p_post_id)), false);
      -- Se compara con lo último que se dijo de los implementos desde entonces: su entrega, o un inventario.
      select h.id, h.actor_id into v_compare, v_related from public.post_handovers h
       where h.post_id = p_post_id and (h.id = v_last.ref and v_last.why = 'delivered'
              or h.kind = 'inventory' and (v_last.at is null or coalesce(h.happened_at, h.created_at) >= v_last.at))
       order by coalesce(h.happened_at, h.created_at) desc, h.id = v_last.ref, h.id desc limit 1;
      if v_no_delivery then v_related := v_last.guard_id; end if;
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
       and not exists (select 1 from public.post_handovers h where h.post_id = p_post_id and h.id <> v_id and coalesce(h.happened_at, h.created_at) > p_at)  -- un acta que entra tarde no pisa lo que se dijo después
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
    select t.kind, t.title into v_kind, v_title from (values
      (1, v_license is false, 'arma_sin_licencia', 'Arma sin licencia vigente'),
      (2, v_mismatch, 'relevo_no_cuadra', 'El relevo no cuadra'),
      (3, v_no_delivery, 'relevo_sin_entrega', 'Relevo sin entrega'),
      (4, p_kind = 'delivery', 'entrega_con_novedades', 'Entrega con novedades'),
      (5, p_kind = 'inventory', 'inventario_con_novedades', 'Inventario con novedades'),
      (6, true, 'recepcion_con_novedades', 'Recepción con novedades')) t(ord, applies, kind, title) where t.applies order by t.ord limit 1;
    perform private.alert_open(
      p_kind => v_kind, p_company_id => v_site.company_id, p_site_id => v_site.id, p_post_id => p_post_id,
      p_guard_id => case when v_role = 'guard' then v_uid end, p_related_guard_id => v_related, p_source => 'handover',
      p_source_id => v_id, p_severity => v_sev, p_title => v_title || ' · ' || v_post.name,
      p_detail => array_to_string(v_lines, E'\n'), p_repeat_fails => true);
  end if;

  perform set_config('app.in_handover', 'off', true);
  return query select v_id, v_result, v_sev, nullif(array_to_string(v_lines, E'\n'), '');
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
  v_shift uuid;
begin
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select s.* into v_site from public.sites s where s.id = p_site_id and s.active;
  if not found then raise exception '%', coalesce(private.site_not_yours(v_uid, p_site_id), 'Este sitio ya no existe. Llame a su supervisor.') using errcode = '42501'; end if;
  -- Iniciar turno puede terminar la cobertura de quien cubre el sitio (private.cover_release). Eso cambia quién va, así
  -- que pasa por el mismo orden que todo lo demás (private.cover_lock) y ANTES de escribir nada del turno. Sin esto, el
  -- inicio de turno y la llegada de quien cubre se esperaban uno a otro: a quien cubría le salía un error y, peor, el
  -- inicio se guardaba y la cobertura no terminaba, sin aviso a nadie.
  if p_kind = 'shift_start' then
    perform private.cover_lock(p_site_id);
    v_shift := private.entry_gate(v_uid, p_site_id, null, private.note_judged(p_client_id, coalesce(p_at, now())));
  elsif not exists (select 1 from public.guard_sites gs where gs.guard_id = v_uid and gs.site_id = p_site_id and gs.active) then
    raise exception '%', private.site_not_yours(v_uid, p_site_id) using errcode = '42501';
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
     client_id, happened_at, offline, location_state, shift_id)
  values
    (v_site.company_id, v_uid, p_site_id, p_device_id, p_kind, p_method, p_face_score, p_matched_guard_id,
     p_lat, p_lng, v_dist::real, v_within, cardinality(v_reasons) > 0, nullif(array_to_string(v_reasons, '; '), ''), p_photo_path,
     p_client_id, p_at, p_offline, case when p_proof = 'selfie' then 'pending' end, v_shift)
  returning id into v_id;

  return query select v_id, v_within, cardinality(v_reasons) > 0, nullif(array_to_string(v_reasons, '; '), '');
end $function$;

CREATE OR REPLACE FUNCTION private.shift_events_from_verification()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_at timestamptz := coalesce(new.happened_at, new.created_at);
begin
  begin
    if new.kind = 'shift_start' then
      perform private.shift_apply(new.shift_id, 'arrival', 'app', v_at,
                                  new.guard_id, null, null, new.id, new.guard_id, new.site_id);
    end if;
  exception when others then
    raise warning 'shift_events_from_verification: %', sqlerrm;
  end;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION public.guard_context()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_me public.profiles%rowtype;
begin
  select * into v_me from public.profiles where id = v_uid and active and role = 'guard';
  if not found then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'server_time', now(), 'duty', (select d || jsonb_build_object('stale', d -> 'let_go') from private.guard_duty_now(v_uid) d), 'duty_lost', private.guard_duty_lost(v_uid), 'covering', private.guard_covering(v_uid),
    'guard', jsonb_build_object('id', v_me.id, 'name', v_me.full_name, 'phone', v_me.phone,
                                'avatar_path', v_me.avatar_path),
    'company', (select jsonb_build_object('id', c.id, 'name', c.name, 'code', c.code,
                                          'face_required', c.face_required)
                from public.companies c where c.id = v_me.company_id),
    'sites', coalesce((
      select jsonb_agg(jsonb_build_object(
        'site_id', s.id, 'name', s.name, 'address', s.address,
        'lat', s.lat, 'lng', s.lng, 'radius_m', s.radius_m,
        'visitor_control', s.visitor_control, 'rounds_required', s.rounds_required,
        'vehicle_doc_rule', s.vehicle_doc_rule, 'entry_mode', s.entry_mode,
        'site_mode', s.site_mode,
        'units', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'label', u.label) order by u.sort_order), '[]'::jsonb)
                  from public.site_units u where u.site_id = s.id and u.active),
        'emergency', (select coalesce(jsonb_agg(jsonb_build_object('kind', en.kind, 'label', en.label, 'phone', en.phone)
                       order by en.sort_order), '[]'::jsonb)
                      from public.site_emergency_numbers en where en.site_id = s.id and en.active),
        'sms_contacts', (select coalesce(jsonb_agg(jsonb_build_object('name', c.full_name, 'phone', c.phone, 'wave', c.wave)
                          order by c.wave, c.full_name), '[]'::jsonb)
                         from (select sp.full_name, sp.phone, 1 as wave
                                 from public.supervisor_sites ss2
                                 join public.profiles sp on sp.id = ss2.supervisor_id and sp.active and sp.role = 'supervisor'
                                where ss2.site_id = s.id and sp.phone is not null
                               union all select mo.full_name, mo.phone, 1
                                 from public.profiles mo
                                where mo.company_id = s.company_id and mo.active and mo.role = 'monitoreo'
                                  and mo.phone is not null
                                  and (mo.id in (select private.monitor_on_duty(s.company_id))
                                       or not exists (select 1 from private.monitor_on_duty(s.company_id)))
                               union all
                               select ad.full_name, ad.phone, 2
                                 from public.profiles ad
                                where ad.company_id = s.company_id and ad.active and ad.role = 'company_admin'
                                  and ad.phone is not null) c),
        'my_post_id', gs.post_id,
        'entries', (select jsonb_agg(to_jsonb(x) order by x.ok desc, x.from_at nulls last) from private.post_entry(v_uid, s.id) x),
        'posts', (select coalesce(jsonb_agg(jsonb_build_object(
                     'id', p.id, 'name', p.name, 'orders', p.orders, 'orders_updated_at', p.orders_updated_at,
                     'cover_from', p.cover_from, 'cover_to', p.cover_to, 'shift_hours', p.shift_hours,
                     'last', (select jsonb_build_object('kind', h.kind, 'actor_id', h.actor_id,
                                                        'actor_name', a.full_name, 'at', h.created_at)
                              from public.post_handovers h
                              left join public.profiles a on a.id = h.actor_id
                              where h.post_id = p.id
                              order by h.created_at desc, h.id desc limit 1))
                   order by p.sort_order), '[]'::jsonb)
                  from public.site_posts p where p.site_id = s.id and p.active),
        'supervisors', (select coalesce(jsonb_agg(jsonb_build_object(
                           'id', sp.id, 'name', sp.full_name, 'phone', sp.phone, 'avatar_path', sp.avatar_path)
                         order by (sp.phone is null), sp.full_name), '[]'::jsonb)
                        from public.supervisor_sites ss
                        join public.profiles sp on sp.id = ss.supervisor_id and sp.active and sp.role = 'supervisor'
                        where ss.site_id = s.id))
        order by s.name)
      from public.guard_sites gs
      join public.sites s on s.id = gs.site_id and s.active
      where gs.guard_id = v_uid and gs.active), '[]'::jsonb),
    'shifts', coalesce((
      select jsonb_agg(jsonb_build_object('id', sh.id, 'site_id', sh.site_id, 'post_id', sh.post_id,
                                          'starts_at', sh.starts_at, 'ends_at', sh.ends_at)
                       order by sh.starts_at)
      from public.shifts sh
      where sh.guard_id = v_uid and not sh.cancelled
        and sh.ends_at > now() - interval '12 hours' and sh.starts_at < now() + interval '36 hours'), '[]'::jsonb),
    -- Tiene un puesto y su turno es de otro: el que tiene y el que le toca. El teléfono muestra ese y ninguno más. Quien cubre está donde lo mandaron.
    'move_to', (select jsonb_build_object('site_id', sh.site_id, 'shift_id', sh.id, 'from_id', h.post_id, 'from_name', h.post_name, 'to_id', b.id, 'to_name', b.name)
                  from private.guard_post_held(v_uid) h join public.shifts sh on sh.guard_id = v_uid and sh.site_id = h.site_id and not sh.cancelled
                       and private.arrival_from(sh.starts_at) <= now() and sh.ends_at > now()
                  join public.site_posts b on b.id = sh.post_id and b.id <> h.post_id
                 where not h.covering and private.guard_covering(v_uid) is null
                   and not exists (select 1 from public.shifts k where k.guard_id = v_uid and k.post_id = h.post_id and not k.cancelled and private.arrival_from(k.starts_at) <= now() and k.ends_at > now())
                 order by sh.starts_at limit 1),
    -- Turno doble: turnos míos sin confirmar cuyo puesto ya tengo desde antes. La app pide "Sigo en el puesto" a su hora.
    'stay', coalesce((
      select jsonb_agg(jsonb_build_object('shift_id', sh.id, 'site_id', sh.site_id, 'post_id', st.post_id,
                                          'starts_at', sh.starts_at, 'ends_at', sh.ends_at, 'since', st.since) order by sh.starts_at)
        from public.shifts sh cross join lateral private.shift_stay(sh.id) st
       where sh.guard_id = v_uid and not sh.cancelled and sh.ends_at > now() and sh.starts_at < now() + interval '16 hours'), '[]'::jsonb),
    'docs', coalesce((
      select jsonb_agg(jsonb_build_object('name', d.type_name, 'expires_on', d.expires_on,
                                          'status', d.status, 'days_left', d.days_left))
      from public.document_alerts(v_me.company_id, 30) d
      where d.owner_id = v_uid), '[]'::jsonb),
    'responses', coalesce((
      select jsonb_agg(jsonb_build_object('alert_id', al.id, 'title', al.title, 'kind', al.response_kind,
                                          'name', al.response_name, 'note', al.response_note, 'at', al.response_at)
                       order by al.response_at desc)
      from public.alerts al
      where al.guard_id = v_uid and al.response_at > now() - interval '12 hours'), '[]'::jsonb),
    -- Todos los pánicos que siguen sin informe, del más nuevo al más viejo. 'pending_report' (uno solo) es para los APK anteriores.
    'pending_reports', private.guard_pending_reports(v_uid),
    'pending_report', private.guard_pending_reports(v_uid) -> 0
  );
end $function$;

CREATE OR REPLACE FUNCTION private.shift_events_from_handover()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_at timestamptz := coalesce(new.happened_at, new.created_at);
begin
  begin
    if coalesce(new.rotation, false) then
      null;  -- cambió de puesto dentro del mismo sitio: el turno sigue igual
    elsif new.actor_id is not null and new.kind = 'reception' then
      perform private.shift_apply(new.shift_id, 'arrival', 'handover', v_at,
                                  new.actor_id, null, null, new.id, new.actor_id, new.site_id);
    elsif new.actor_id is not null and new.kind = 'delivery' then
      perform private.shift_apply(new.shift_id, 'delivered', 'handover', v_at,
                                  new.actor_id, null, null, new.id, new.actor_id, new.site_id);
    end if;
  exception when others then
    raise warning 'shift_events_from_handover: %', sqlerrm;
  end;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION private.handover_displace()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_mine timestamptz;
  v_post text;
  v_by text;
  v_hm text;
  o record;
begin
  if new.kind <> 'reception' or new.actor_id is null then return null; end if;
  -- Entró tarde y otro ya lo había recibido después: al que relevaron es a él, y no saca a nadie. Queda anotado para que su teléfono se lo diga,
  -- sin aviso ni renglón de "no entregó": su entrega puede venir detrás.
  -- Salvo que ese otro siga ahí sin que le tocara: entonces vale quien recibió primero. Una hora sin comprobar nunca saca a quien ya está.
  v_mine := private.note_judged(new.client_id, coalesce(new.happened_at, new.created_at));
  select t.handover_id, t.guard_id, t.at, greatest(t.at, x.starts_at) as t0, s.reception_id is not null as holds into o
    from private.post_taken_after(new.post_id, new.actor_id, v_mine) t
    left join public.post_stays s on s.reception_id = t.handover_id and s.ended_at is null
    left join public.post_handovers h on h.id = t.handover_id left join public.shifts x on x.id = h.shift_id;
  if found and (not o.holds or v_mine <> coalesce(new.happened_at, new.created_at)
     or not exists (select 1 from private.guard_slots(new.actor_id, o.at) g where g.post_id = new.post_id and not g.over and g.starts_at <= o.t0 and g.ends_at > o.t0)) then
    insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason, by_handover_id, by_guard_id, ended_at)
    values (new.company_id, new.site_id, new.post_id, new.id, new.actor_id, 'displaced', o.handover_id, o.guard_id, new.created_at);
    return null;
  end if;
  select sp.name into v_post from public.site_posts sp where sp.id = new.post_id;
  select pr.full_name into v_by from public.profiles pr where pr.id = new.actor_id;
  v_hm := private.hora(new.company_id, coalesce(new.happened_at, new.created_at));
  for o in
    select oc.reception_id, oc.guard_id, oc.since
      from private.post_people(new.post_id) oc
     where oc.reception_id is not null and oc.reception_id <> new.id and oc.guard_id <> new.actor_id
     order by oc.since desc, oc.reception_id desc
  loop
    insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason,
                                         by_handover_id, by_guard_id, ended_at)
    values (new.company_id, new.site_id, new.post_id, o.reception_id, o.guard_id, 'displaced',
            new.id, new.actor_id, new.created_at)
    on conflict (reception_id) do nothing;
    begin
      insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label,
                                   category, body, happened_at)
      values (gen_random_uuid(), new.company_id, new.site_id, new.post_id, null, 'Sistema', null, 'relevo',
              coalesce(v_by, 'Un guarda') || ' recibió ' || coalesce(v_post, 'el puesto') || ' a las ' || v_hm
              || '. ' || coalesce((select full_name from public.profiles where id = o.guard_id), 'El guarda anterior')
              || ' quedó sin puesto sin haberlo entregado.',
              coalesce(new.happened_at, new.created_at));
      perform private.push_enqueue(o.guard_id, new.company_id, 'post_lost', 'Ya no tiene el puesto',
        private.post_lost_text(o.reception_id),
        'post_lost:' || o.reception_id::text, jsonb_build_object('site_id', new.site_id), interval '2 hours');
    exception when others then
      raise warning 'handover_displace aviso: %', sqlerrm;
    end;
  end loop;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION private.post_taken_after(p_post uuid, p_guard uuid, p_at timestamp with time zone)
 RETURNS TABLE(handover_id uuid, guard_id uuid, at timestamp with time zone, known_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 1
 SET search_path TO ''
AS $function$
  -- Quién recibió este puesto después que esta persona, por la hora del toque [p_at] y no por la de entrada: hasta ahí llega lo suyo.
  -- No cuenta la recepción que perdió ante una anterior (private.handover_displace): dos recibieron sin señal y vale la primera.
  select k.id, k.actor_id, coalesce(k.happened_at, k.created_at), k.created_at
    from public.post_handovers k
   where k.post_id = p_post and k.kind = 'reception' and k.actor_id <> p_guard and coalesce(k.happened_at, k.created_at) > p_at
     and not exists (select 1 from public.post_holder_ends n join public.post_handovers b on b.id = n.by_handover_id
                      where n.reception_id = k.id and n.reason = 'displaced' and coalesce(b.happened_at, b.created_at) < coalesce(k.happened_at, k.created_at))
   order by 3, k.created_at, k.id limit 1
$function$;

CREATE OR REPLACE FUNCTION private.post_stay_over(p_post uuid, p_reception uuid, p_cover uuid, p_at timestamp with time zone)
 RETURNS TABLE(at timestamp with time zone, reason text, ref uuid, known_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 1
 SET search_path TO ''
AS $function$
  select x.at, x.reason, x.ref, x.known_at from (
    -- Lo TIENE hasta que se lo cierran, entrega en ese sitio o recibe cualquier puesto.
    -- Si se lo recibió otro: a la hora del toque de ese otro. Si ese recibió antes que él, lo suyo no llegó a empezar.
    select case when n.reason = 'displaced' then 3 else 1 end as o, case when n.reason = 'displaced' then greatest(coalesce(k.happened_at, k.created_at), coalesce(r.happened_at, r.created_at)) else n.ended_at end as at, n.reason, n.reception_id as ref, n.ended_at as known_at
      from public.post_holder_ends n join public.post_handovers r on r.id = n.reception_id left join public.post_handovers k on k.id = n.by_handover_id
     where n.reception_id = p_reception
    union all
    -- Si ese otro se supo antes que él (los teléfonos no suben en orden), lo mismo.
    select 3, t.at, 'displaced', p_reception, greatest(t.known_at, r.created_at)
      from public.post_handovers r cross join lateral private.post_taken_after(r.post_id, r.actor_id, coalesce(r.happened_at, r.created_at)) t where r.id = p_reception and r.kind = 'reception'
    union all
    -- Lo siguiente que firmó, por la hora del toque: con dos teléfonos, lo de antes puede entrar después.
    select 2, coalesce(z.happened_at, z.created_at),
           case when z.kind = 'delivery' then 'delivered' when z.post_id = p_post then 'renewed' else 'moved' end, z.id, greatest(z.created_at, r.created_at)
      from public.post_handovers r
      cross join lateral (
        select h.* from public.post_handovers h
         where h.actor_id = r.actor_id and (coalesce(h.happened_at, h.created_at), h.created_at, h.id) > (coalesce(r.happened_at, r.created_at), r.created_at, r.id)
           and (h.kind = 'reception' or h.kind = 'delivery' and h.site_id = r.site_id)
         order by coalesce(h.happened_at, h.created_at), h.created_at, h.id limit 1) z
     where r.id = p_reception
    union all
    -- Lo CUBRE hasta que se va o lo relevan, firma un acta después de haber tocado "Llegué" (recibe cualquier puesto o entrega ese).
    select 1, coalesce(f.happened_at, f.created_at), case when f.actor_id = c.covered_by then 'cover_left' else 'cover_relieved' end, f.id, f.created_at
      from public.shift_events f join public.shift_events c on c.id = f.ref_id
     where f.ref_id = p_cover and f.event = 'cover_ended'
    union all
    select 2, coalesce(z.happened_at, z.created_at), case when z.kind = 'delivery' then 'delivered' else 'received' end, z.id, greatest(z.created_at, a.created_at)
      from public.shift_events a join public.shift_events c on c.id = a.ref_id
      cross join lateral (
        select h.* from public.post_handovers h
         where h.actor_id = c.covered_by and coalesce(h.happened_at, h.created_at) >= coalesce(a.happened_at, a.created_at)
           and (h.kind = 'reception' or h.kind = 'delivery' and h.post_id = p_post)
         order by coalesce(h.happened_at, h.created_at), h.created_at, h.id limit 1) z
     where a.ref_id = p_cover and a.event = 'cover_arrived') x
   order by x.at, x.o limit 1
$function$;

CREATE OR REPLACE FUNCTION private.temp_assign_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  t record;
  v_n int := 0;
begin
  -- Un turno en un sitio que no es de los suyos le da la entrada a ese sitio mientras dure (igual que un envío a cubrir).
  for t in select sh.id, sh.guard_id, sh.site_id, sh.post_id, sh.company_id, sh.ends_at, sh.created_by from public.shifts sh
            where sh.ends_at > now() and sh.starts_at < now() + interval '36 hours' and not sh.cancelled and not sh.is_cover
              and not exists (select 1 from public.guard_sites g where g.guard_id = sh.guard_id and g.site_id = sh.site_id and g.active and not g.temp)
              and not exists (select 1 from public.guard_temp_assignments a where a.shift_id = sh.id and a.guard_id = sh.guard_id and a.ended_at is null and a.valid_until >= sh.ends_at)
            order by sh.guard_id, sh.site_id, sh.id
  loop
    if not private.cover_lock(t.site_id, false) then continue; end if;
    perform private.site_access_give(t.guard_id, t.site_id, t.post_id, t.company_id, t.id, null, t.ends_at, t.created_by, null);
  end loop;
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
end $function$;

-- Lo que lee quien perdió el puesto porque otro lo recibió: el aviso y la app dicen lo mismo.
create function private.post_lost_text(p_reception uuid) returns text language sql stable security definer set search_path to '' as $f$
  select coalesce(p.full_name, 'Otro guarda') || ' recibió ' || sp.name || ' a ' || private.when_text(n.company_id, x.his, now())
      || case when x.his < x.mine then ', antes que usted' else '' end
      || '. Lo que usted registró quedó guardado. Si su turno no ha terminado, llame a su supervisor para que le diga a qué puesto ir.'
    from public.post_holder_ends n join public.site_posts sp on sp.id = n.post_id left join public.profiles p on p.id = n.by_guard_id
    join public.post_handovers m on m.id = n.reception_id join public.post_handovers k on k.id = n.by_handover_id
   cross join lateral (select coalesce(m.happened_at, m.created_at) as mine, coalesce(k.happened_at, k.created_at) as his) x
   where n.reception_id = p_reception and n.reason = 'displaced'
$f$;

CREATE OR REPLACE FUNCTION public.guard_duty_ended()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object('reason', e.reason, 'post_id', e.post_id, 'post', sp.name, 'site_id', e.site_id, 'at', e.ended_at,
                            'by', case when e.reason = 'displaced' then pr.full_name end, 'say', private.post_lost_text(e.reception_id))
    from public.post_holder_ends e
    join public.site_posts sp on sp.id = e.post_id
    left join public.profiles pr on pr.id = e.by_guard_id
   where e.guard_id = (select auth.uid()) and private.user_role() = 'guard'
     and e.reason in ('admin_closed', 'displaced', 'abandoned') and e.ended_at > now() - interval '15 days'
     and not exists (select 1 from public.post_handovers h
                      where h.actor_id = e.guard_id and h.kind in ('reception', 'delivery') and h.created_at > e.ended_at)
   order by e.ended_at desc limit 1
$function$;

CREATE OR REPLACE FUNCTION public.record_handover(p_client_id uuid, p_post_id uuid, p_kind text, p_items jsonb, p_note text DEFAULT NULL::text, p_device_id uuid DEFAULT NULL::uuid, p_shift_id uuid DEFAULT NULL::uuid, p_orders_seen boolean DEFAULT false, p_lat double precision DEFAULT NULL::double precision, p_lng double precision DEFAULT NULL::double precision, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_phone_key uuid DEFAULT NULL::uuid, p_clock jsonb DEFAULT NULL::jsonb)
 RETURNS TABLE(r_id uuid, r_result text, r_severity text, r_detail text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  h public.post_handovers%rowtype;
  rec record;
  v_co uuid;
  v_site uuid;
  v_strict boolean;
  v_at timestamptz;
  v_sure boolean;          -- ¿esa hora es de fiar? Si no, vale la de llegada del aviso
  v_nosig boolean;         -- entró tarde y se sabe a qué hora fue: se guardó sin señal
  v_arrival public.shift_events%rowtype;
begin
  if p_client_id is not null then
    select * into h from public.post_handovers where client_id = p_client_id;
    if found then
      if h.actor_id is distinct from (select auth.uid()) then
        raise exception 'no autorizado' using errcode = '42501';
      end if;
      return query select h.id, h.result, h.severity,
        (select a.detail from public.alerts a where a.source = 'handover' and a.source_id = h.id);
      return;
    end if;
  end if;
  select t.decides_at, t.sure, t.sure and t.late into v_at, v_sure, v_nosig
    from private.note_take('handover', coalesce(p_client_id, p_post_id),
                           (select sp.site_id from public.site_posts sp where sp.id = p_post_id), p_happened_at, p_clock) t;
  if p_kind = 'delivery' then
    -- Nadie entrega antes de recibir: si la hora de su recepción no se pudo comprobar (vale la de cuando entró), la entrega va después.
    v_at := greatest(v_at, (select coalesce(x.happened_at, x.created_at) from public.post_handovers x
                             where x.post_id = p_post_id and x.actor_id = (select auth.uid()) and x.kind = 'reception'
                             order by x.created_at desc limit 1));
  end if;
  if p_kind = 'reception' then
    select p.company_id into v_co from public.profiles p where p.id = (select auth.uid());
    v_strict := private.shift_rule(v_co, 'strict_start')
                and coalesce(current_setting('app.rotation', true), 'off') <> 'on';
    if v_strict or (p_phone_key is not null and not v_nosig) then
      select sp.site_id into v_site from public.site_posts sp where sp.id = p_post_id;
      -- Estricto: recibir el puesto exige haber iniciado turno (llegada aceptada, no rechazada ni fuera/sin ubicación).
      if v_strict and private.user_role() = 'guard' and v_site is not null
         and not exists (select 1 from public.shift_verifications v
                          where v.guard_id = (select auth.uid()) and v.site_id = v_site and v.kind = 'shift_start'
                            and v.created_at > now() - interval '14 hours'
                            and (v.location_state is null or v.location_state in ('pending', 'confirmed'))) then
        raise exception 'primero inicie su turno en el puesto: falta su llegada aceptada' using errcode = '22023';
      end if;
      if v_site is not null and private.phones_required_for(v_co, v_site)
         and not exists (select 1 from public.company_phones f
                          where f.company_id = v_co and f.phone_key = p_phone_key and f.status = 'approved')
         and not private.phone_grant_ok(v_co, (select auth.uid()), true) then
        raise exception 'teléfono no registrado' using errcode = '22023';
      end if;
    end if;
  end if;
  -- El puesto manda: de turno en otro teléfono vivo, desde este no se recibe otro puesto.
  if p_kind = 'reception' then perform private.duty_phone_guard(p_phone_key); end if;
  select * into rec from private.submit_handover_do(p_post_id, p_kind, p_items, p_note, p_device_id, p_shift_id, p_orders_seen, p_lat, p_lng,
                                                    p_client_id, v_at, v_nosig);
  -- El teléfono con el que recibe queda como el del turno: otro teléfono suyo no se lo puede quedar en silencio.
  if p_kind = 'reception' and private.user_role() = 'guard' then
    perform private.duty_phone_check((select auth.uid()), p_phone_key, null);
  end if;
  -- Igual que al iniciar turno: una hora que no se puede comprobar queda "Hora por revisar" si de ella sale la llegada.
  if not v_sure then
    select * into v_arrival from public.shift_events e where e.event = 'arrival' and e.source_id = rec.r_id;
    if v_arrival.id is not null then
      perform private.shift_apply(v_arrival.shift_id, 'clock_flag', 'app', now(), v_arrival.guard_id,
        'El teléfono marcaba ' || private.hora(v_arrival.company_id, p_happened_at) || ' y no se puede comprobar: se anotó la hora en que llegó el aviso.',
        null, v_arrival.id, v_arrival.guard_id, v_arrival.site_id, null, null, null, v_arrival.id);
    end if;
    -- Entró por la hora que dijo su teléfono: queda escrito en el sitio, tenga o no un turno donde marcarlo.
    if p_kind = 'reception' then
      insert into public.site_log (id, company_id, site_id, post_id, author_name, category, body, happened_at)
      select gen_random_uuid(), x.company_id, x.site_id, x.post_id, 'Sistema', 'relevo', p.full_name || ' recibió ' || sp.name || ' con una hora por revisar: su teléfono marcaba '
             || private.when_text(x.company_id, p_happened_at, now()) || ' y no se puede comprobar. El registro entró a ' || private.when_text(x.company_id, x.created_at, now()) || '.', x.created_at
        from public.post_handovers x join public.profiles p on p.id = x.actor_id join public.site_posts sp on sp.id = x.post_id where x.id = rec.r_id;
    end if;
  end if;
  return query select rec.r_id, rec.r_result, rec.r_severity, rec.r_detail;
end $function$;

CREATE OR REPLACE FUNCTION public.shift_clock_review(p_shift uuid, p_decision text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_st jsonb;
  v_arr uuid;
  v_name text;
  v_role text;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null or not private.photo_manages_site(v_site.id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := private.acting_role(v_site.id);
  if p_decision not in ('accept', 'adjust') then
    raise exception 'Decisión no válida.' using errcode = '22023';
  end if;
  v_arr := (private.shift_facts(p_shift) ->> 'clock_arrival')::uuid;
  if v_arr is null then
    raise exception 'Este turno no tiene llegada que revisar.' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  perform private.shift_apply(p_shift, 'clock_review', 'manual', now(), v_uid,
                              case p_decision when 'accept' then 'Se aceptó la hora del teléfono' else 'Se usó la hora del servidor' end,
                              null, null, null, null, v_name, v_role, p_decision, v_arr);
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'shift_clock_review', sh.guard_id,
          v_site.name || ' · ' || case p_decision when 'accept' then 'hora del teléfono aceptada' else 'hora del servidor' end);
end $function$;

-- Lo que se anotó sin decir de qué turno era. Es de este solo si el guarda tuvo ESE puesto en horas de ESE turno: lo dice la estancia.
-- Contesta solo cuáles: quien mira los lee con sus propios permisos.
-- Un turno viejo sin puesto se lee como hoy: vale cualquiera de su sitio. Parte de los hechos de esas horas, no de la historia del guarda.
create or replace function private.shift_unnamed(p_shift uuid) returns setof uuid
language sql stable security definer set search_path to '' as $f$
  select e.id from (select x.*, private.shift_post(x.id) as at_post from public.shifts x where x.id = p_shift) sh
    join public.shift_events e on e.guard_id = sh.guard_id and e.site_id = sh.site_id and e.shift_id is null
     and e.happened_at between private.arrival_from(sh.starts_at) and sh.ends_at + interval '4 hours'
    cross join lateral (select r.* from public.post_stays r where e.event = 'arrival' and e.happened_at <= sh.ends_at and r.reception_id = e.source_id
                        union all
                        select r.* from public.post_stays r where e.event = 'delivered' and r.reason = 'delivered' and r.ended_ref = e.source_id) s
   where s.since < sh.ends_at and coalesce(s.ended_at, 'infinity') > sh.starts_at and s.post_id = coalesce(sh.at_post, s.post_id)
$f$;

grant execute on function private.shift_unnamed(uuid) to authenticated, service_role;

CREATE OR REPLACE FUNCTION private.shift_facts(p_shift uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'shift_id', sh.id, 'site_id', sh.site_id, 'guard_id', sh.guard_id,
    'scheduled', w.starts_at, 'ends_at', w.ends_at, 'grace', sh.grace_minutes,
    'arrived_at', att.t, 'via', arr.via, 'arrival_reason', arr.reason, 'arrival_by', arr.actor_name,
    'phone_at', arr.phone_at, 'server_at', arr.created_at,
    'clock_flag', clk.id is not null, 'clock_reviewed', coalesce(clk.reviewed, false), 'clock_arrival', clk.ref_id, 'clock_decision', rv.decision,
    'clock_note', clk.reason,
    'double_of', dbl.prev_shift, 'stayed', coalesce(dbl.stayed, false),
    'late_min', case when coalesce(dbl.stayed, false) then 0 when att.t is not null
                     then greatest(0, floor(extract(epoch from (att.t - w.starts_at)) / 60)::int - sh.grace_minutes) end,
    'seen_by', coalesce(seen.actor_name, cl.actor_name),
    'seen_at', coalesce(seen.happened_at, cl.happened_at),
    'closed_outcome', cl.outcome, 'closed_by', cl.actor_name, 'closed_at', cl.happened_at,
    'delivered_at', dl.happened_at, 'cut_at', w.cut_at,
    'covered_by', cov.covered_by, 'covered_by_name', cov.covered_by_name, 'covered_from', cov.cover_from,
    'cover_kind', cov.cover_kind, 'cover_note', cov.reason, 'cover_marked_by', cov.actor_name,
    'cover_event', cov.id, 'cover_at', cov.happened_at, 'cover_arrived_at', cva.happened_at,
    'cover_arrival_note', cva.reason, 'cover_no_gps', coalesce(cva.via in ('manual', 'qr'), false), 'cover_needs_arrival', coalesce(cov.needs_arrival, false))
  from public.shifts sh
  -- El turno entero. Llegar, entregar o faltar es de la persona y de su turno, no de cada parte en la que lo dejó un cambio de puesto.
  cross join lateral (select coalesce(min(k.starts_at), sh.starts_at) as starts_at, coalesce(max(k.ends_at), sh.ends_at) as ends_at,
                             case when sh.part_of is null then array[sh.id] else private.shift_parts(sh.id) end as ids,
                             -- Lo que falta se canceló desde esta hora: sin esto, quien nunca llegó saldría con una falta de unos minutos.
                             (select min(c.starts_at) from public.shifts c where c.part_of = sh.part_of and c.cancelled and not sh.cancelled) as cut_at
                        from public.shifts k where k.part_of = sh.part_of and not k.cancelled and not sh.cancelled) w
  left join lateral (
    select e.* from (select x.* from public.shift_events x where x.shift_id = any (w.ids) and x.event = 'arrival'
                    union all select u.* from unnest(w.ids) k cross join lateral private.shift_unnamed(k) q(id) join public.shift_events u on u.id = q.id where u.event = 'arrival') e
     order by case e.via when 'app' then 1 when 'handover' then 2 else 3 end, e.happened_at
     limit 1) arr on true
  left join lateral (
    -- Cualquier llegada suya en este turno, primero la que nadie ha revisado: quien vuelve a recibir más tarde también queda marcado.
    select e.*, v.reviewed from public.shift_events e
     cross join lateral (select exists (select 1 from public.shift_events q where q.event = 'clock_review' and q.ref_id = e.ref_id) as reviewed) v
     where e.event = 'clock_flag' and (e.ref_id = arr.id or e.shift_id = any (w.ids))
     order by v.reviewed, e.ref_id = arr.id desc, e.happened_at limit 1) clk on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'clock_review' and e.ref_id = arr.id
     order by e.happened_at desc limit 1) rv on true
  -- La hora que vale: la del teléfono, salvo que quien revisó haya elegido la del servidor.
  left join lateral (
    select case when rv.decision = 'adjust' then arr.created_at else arr.happened_at end as t) att on true
  left join lateral private.shift_double(coalesce(sh.part_of, sh.id), att.t) dbl on att.t is not null
  left join lateral (
    select e.* from public.shift_events e where e.event = 'late_seen' and e.shift_id = any (w.ids)
     order by e.happened_at limit 1) seen on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'absence_closed' and e.shift_id = any (w.ids)
     order by e.happened_at desc limit 1) cl on true
  left join lateral (
    select e.* from (select x.* from public.shift_events x where x.event in ('covered', 'cover_ended') and x.shift_id = sh.id order by x.happened_at desc limit 1) e where e.event = 'covered') cov on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = cov.id
     order by e.happened_at limit 1) cva on true
  left join lateral (
    select e.* from (select x.* from public.shift_events x where x.shift_id = any (w.ids) and x.event = 'delivered'
                    union all select u.* from unnest(w.ids) k cross join lateral private.shift_unnamed(k) q(id) join public.shift_events u on u.id = q.id where u.event = 'delivered') e
     where (arr.happened_at is null or e.happened_at >= arr.happened_at)
     order by e.happened_at desc limit 1) dl on true
  where sh.id = p_shift
$function$;

-- Nadie la usa desde "el turno dice su puesto".
drop function private.post_hours_now(uuid, timestamptz);

revoke all on function
  private.shift_was_write(),
  private.guard_slots(uuid, timestamptz),
  private.post_held_at(uuid, timestamptz),
  private.can_deliver(uuid, uuid),
  private.post_entry(uuid, uuid, timestamptz),
  private.when_text(uuid, timestamptz, timestamptz),
  private.entry_gate(uuid, uuid, uuid, timestamptz),
  private.site_access_give(uuid, uuid, uuid, uuid, uuid, uuid, timestamptz, uuid, text),
  private.post_lost_text(uuid),
  private.note_judged(uuid, timestamptz),
  private.shift_unnamed(uuid)
  from public, anon;

-- ───────────────────────── Las tablas, al final ─────────────────────────
-- Todo lo de arriba no las necesitaba. Aquí se toman poco rato y sin formarse: 2 segundos, y si no se puede, se sueltan y se vuelve a intentar.
-- Solo se espera la primera, sin tener ninguna: esperar otra con una en la mano se cruza con el guarda que está recibiendo, y uno de los dos falla.
do $$
begin
  for i in 1..30 loop
    begin
      set local lock_timeout = '2s';
      lock table public.post_handovers in access exclusive mode;
      lock table public.shift_verifications in access exclusive mode nowait;
      lock table public.post_stays, public.shifts in share row exclusive mode nowait;
      set local lock_timeout = 0;
      return;
    exception when lock_not_available then perform pg_sleep(0.5); end;
  end loop;
  raise exception 'La tabla de turnos estuvo ocupada todo el tiempo: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

-- Primero se decide quién se queda con el puesto y después se escribe la estancia con esa respuesta.
alter trigger b_handover_displace on public.post_handovers rename to a_handover_displace;

-- El inicio de turno guarda de qué turno es, como ya lo hace la recepción.
alter table public.shift_verifications add column shift_id uuid references public.shifts (id) on delete set null;

-- Cómo era un turno antes de cada cambio: lo que el guarda hizo sin señal se juzga con el turno que tenía a esa hora.
create table private.shift_was (
  id bigint generated always as identity primary key,
  shift_id uuid not null references public.shifts (id) on delete cascade,
  guard_id uuid not null, site_id uuid not null, post_id uuid, starts_at timestamptz not null, ends_at timestamptz not null,
  cancelled boolean not null, until_at timestamptz not null);

create index shift_was_shift_idx on private.shift_was (shift_id, until_at);

create index shift_was_guard_idx on private.shift_was (guard_id, until_at);

create trigger trg_shift_was after update on public.shifts for each row
  when (old.guard_id is distinct from new.guard_id or old.site_id <> new.site_id or old.post_id is distinct from new.post_id
        or old.starts_at <> new.starts_at or old.ends_at <> new.ends_at or old.cancelled <> new.cancelled) execute function private.shift_was_write();

create index if not exists post_stays_delivered on public.post_stays (ended_ref) where reason = 'delivered';

set local check_function_bodies = on;
