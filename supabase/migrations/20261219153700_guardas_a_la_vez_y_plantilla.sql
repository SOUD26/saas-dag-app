-- Dos números separados en el puesto: "guardas a la vez" y "plantilla" (Isaac, 2026-12-19).
--
-- Causa raíz: `site_posts.guards_required` significaba dos cosas. La ficha del sitio lo pide como "Guardas requeridos
-- (incluye al descansero)" = la plantilla del puesto. El servidor lo leía como "cuántos guardas hay A LA VEZ" (cupo del
-- puesto, relevo, tarjeta "1 de 2" y la alerta "Falta un guarda en el puesto" del 20261219133300). Un puesto de 1 guarda
-- con descansero (plantilla 2) daba "Falta un guarda" todo el día. Pasó en Casa, Seguridad Guatemala, el 19/12.
-- Corrección estructural: una columna por cada dato.
--   * `guards_on_duty` (nueva, 1 a 50): cuántos guardas deben estar a la vez. La leen el cupo (`post_holders`,
--     `handover_displace`, `submit_handover`), la tarjeta (`post_occupancy`) y la alerta (`post_short_tick`).
--   * `guards_required` se queda como plantilla (asignados, incluye al descansero) y como "0 = el puesto no pide guarda"
--     (`post_hours_now`). Nadie más la usa para contar presentes.
-- Datos existentes: todos los puestos quedan con 1 guarda a la vez. La ficha nunca preguntó otra cosa que la plantilla,
-- así que ningún número guardado quería decir "a la vez". (En la base real solo un puesto tenía más de 1: Garita
-- principal de Casa, que trabaja con 1.)
-- `save_site`: recibe `guards_on_duty`; si no viene (app anterior) el puesto conserva el suyo y uno nuevo nace con 1.
-- `post_short_tick`: además revisa los puestos con la cuenta abierta aunque ya pidan 1 guarda o estén apagados; antes
-- dejaba de mirarlos y su aviso quedaba abierto para siempre.
-- Las demás funciones son su última definición, tal cual, con ese único cambio.

alter table public.site_posts add column if not exists guards_on_duty int not null default 1;
alter table public.site_posts drop constraint if exists site_posts_guards_on_duty_check;
alter table public.site_posts add constraint site_posts_guards_on_duty_check check (guards_on_duty between 1 and 50);
comment on column public.site_posts.guards_on_duty is 'Guardas que deben estar a la vez en el puesto (cupo). La plantilla, con descansero, es guards_required.';
comment on column public.site_posts.guards_required is 'Plantilla del puesto: guardas asignados, incluye al descansero. 0 = el puesto no pide guarda. No es el cupo.';

-- private.handover_displace: 1 lectura(s) del cupo
CREATE OR REPLACE FUNCTION private.handover_displace()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_cupo int;
  v_post text;
  v_by text;
  v_hm text;
  o record;
begin
  if new.kind <> 'reception' or new.actor_id is null then return null; end if;
  select sp.guards_on_duty, sp.name into v_cupo, v_post from public.site_posts sp where sp.id = new.post_id;
  select pr.full_name into v_by from public.profiles pr where pr.id = new.actor_id;
  v_hm := private.hora(new.company_id, new.created_at);
  for o in
    select oc.reception_id, oc.guard_id, oc.since
      from private.post_occupants(new.post_id) oc
     where oc.reception_id <> new.id and oc.guard_id <> new.actor_id
     order by oc.since desc, oc.reception_id desc
    offset greatest(v_cupo - 1, 0)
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
              || ' (puesto lleno). ' || coalesce((select full_name from public.profiles where id = o.guard_id), 'El guarda anterior')
              || ' quedó sin puesto sin haberlo entregado.',
              coalesce(new.happened_at, new.created_at));
      perform private.push_enqueue(o.guard_id, new.company_id, 'post_lost', 'Ya no tiene el puesto',
        coalesce(v_by, 'Otro guarda') || ' recibió ' || coalesce(v_post, 'su puesto') || ' a las ' || v_hm
        || '. Abra la app para recibir otro puesto o llamar a su supervisor.',
        'post_lost:' || o.reception_id::text, jsonb_build_object('site_id', new.site_id), interval '2 hours');
    exception when others then
      raise warning 'handover_displace aviso: %', sqlerrm;
    end;
  end loop;
  return null;
end $function$;

-- private.post_holders: 1 lectura(s) del cupo
CREATE OR REPLACE FUNCTION private.post_holders(p_site uuid)
 RETURNS TABLE(post_id uuid, post_name text, guard_id uuid, since timestamp with time zone, stale boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select x.post_id, x.name, x.actor_id, x.created_at,
         private.reception_stale(x.actor_id, p_site, x.created_at, x.shift_hours)
    from (select l.id, l.post_id, l.actor_id, l.created_at, sp.name, sp.shift_hours,
                 sp.guards_on_duty as cupo,
                 row_number() over (partition by l.post_id order by l.created_at desc, l.id desc) as rn
            from (select distinct on (h.actor_id) h.id, h.post_id, h.kind, h.actor_id, h.created_at
                    from public.post_handovers h
                   where h.site_id = p_site and h.kind in ('reception', 'delivery') and h.actor_id is not null
                     and h.created_at > now() - interval '15 days'
                   order by h.actor_id, h.created_at desc, h.id desc) l
            join public.site_posts sp on sp.id = l.post_id and sp.active
           where l.kind = 'reception'
             and not exists (select 1 from public.post_holder_ends e where e.reception_id = l.id)) x
   where x.rn <= x.cupo
$function$;

-- public.post_occupancy: 1 lectura(s) del cupo
CREATE OR REPLACE FUNCTION public.post_occupancy(p_site uuid)
 RETURNS TABLE(post_id uuid, post_name text, cupo integer, guards jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not coalesce(private.sees_site(p_site), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return query
    select sp.id, sp.name, sp.guards_on_duty::int,
           coalesce((select jsonb_agg(jsonb_build_object('guard_id', h.guard_id, 'name', pr.full_name, 'since', h.since)
                                      order by h.since)
                       from private.post_holders(p_site) h
                       left join public.profiles pr on pr.id = h.guard_id
                      where h.post_id = sp.id and not h.stale), '[]'::jsonb)
      from public.site_posts sp
     where sp.site_id = p_site and sp.active
     order by sp.sort_order, sp.name;
end $function$;

-- public.submit_handover: 3 lectura(s) del cupo
CREATE OR REPLACE FUNCTION public.submit_handover(p_post_id uuid, p_kind text, p_items jsonb, p_note text DEFAULT NULL::text, p_device_id uuid DEFAULT NULL::uuid, p_shift_id uuid DEFAULT NULL::uuid, p_orders_seen boolean DEFAULT false, p_lat double precision DEFAULT NULL::double precision, p_lng double precision DEFAULT NULL::double precision)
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
  select * into v_post from public.site_posts where id = p_post_id and active for update;
  if not found then
    raise exception 'puesto no encontrado' using errcode = '42501';
  end if;
  select * into v_site from public.sites where id = v_post.site_id;

  if p_kind in ('delivery', 'reception') then
    if v_role is distinct from 'guard' or not v_site.active or not exists (
         select 1 from public.guard_sites gs
         where gs.site_id = v_site.id and gs.guard_id = v_uid and gs.active) then
      raise exception 'guarda no asignado a este sitio' using errcode = '42501';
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
                                     compared_to, orders_seen_at, note, lat, lng, created_at)
  values (v_site.company_id, v_site.id, p_post_id, p_kind, v_uid, p_shift_id, p_device_id, v_compare,
          case when p_orders_seen then coalesce(v_post.orders_updated_at, now()) end,
          left(private.norm_text(p_note), 1000), p_lat, p_lng, clock_timestamp())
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

-- private.post_short_tick
CREATE OR REPLACE FUNCTION private.post_short_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  p record;
  s private.post_short%rowtype;
  v_have int;
  v_gone text;
  v_n int := 0;
begin
  for p in
    select sp.id, sp.site_id, sp.name, sp.guards_on_duty as need, st.company_id, (sp.active and st.active) as vivo
      from public.site_posts sp join public.sites st on st.id = sp.site_id
     where (sp.active and st.active and sp.guards_on_duty >= 2)
        -- También los que tienen la cuenta abierta: si el puesto baja a 1 guarda o se apaga, su aviso se cierra aquí.
        or exists (select 1 from private.post_short x where x.post_id = sp.id)
  loop
    select count(*) into v_have from private.post_guards(p.id) pg where pg.counts;
    if p.vivo and v_have >= 1 and v_have < p.need and private.post_needs_guard(p.id) then
      insert into private.post_short (post_id, since, have, need) values (p.id, now(), v_have, p.need)
      on conflict (post_id) do update set have = excluded.have, need = excluded.need;
      select * into s from private.post_short where post_id = p.id;
      if s.since <= now() - interval '10 minutes' then
        select string_agg(pr.full_name, ', ') into v_gone
          from private.post_guards(p.id) pg join public.profiles pr on pr.id = pg.guard_id
         where not pg.counts;
        insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
        values (p.company_id, p.site_id, p.id,
                (select pg.guard_id from private.post_guards(p.id) pg where not pg.counts order by pg.since desc limit 1),
                'relief', md5(p.id::text || '|falta|' || s.since::text)::uuid, 'orange',
                'Falta un guarda en el puesto',
                p.name || ': hay ' || v_have || ' de ' || p.need || ' guardas desde las ' || private.hora(p.company_id, s.since) || '.'
                || coalesce(' No entregó y no reporta: ' || v_gone || '.', ' Nadie más ha recibido el puesto.'))
        on conflict (source, source_id) do nothing;
        if found then v_n := v_n + 1; end if;
      end if;
    elsif exists (select 1 from private.post_short x where x.post_id = p.id) then
      delete from private.post_short where post_id = p.id;
      update public.alerts a
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = case when not p.vivo then 'El puesto o el sitio ya no está activo.'
                                when v_have >= p.need then 'Resuelta sola: el puesto ya tiene los guardas que pide a la vez (' || p.need || ').'
                                when v_have = 0 then 'El puesto quedó sin ningún guarda: sigue en "Puesto sin guarda".'
                                else 'El puesto ya no debe estar cubierto a esta hora.' end
       where a.source = 'relief' and a.post_id = p.id and a.title = 'Falta un guarda en el puesto' and a.reviewed_at is null;
    end if;
  end loop;
  return v_n;
end $function$;

-- public.save_site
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
    select * into v_site from public.sites where id = p_site_id for update;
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
