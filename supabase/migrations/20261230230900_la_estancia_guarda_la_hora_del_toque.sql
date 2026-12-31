-- La estancia guarda la hora del toque (reglas base 7, 9, 17, 27, 28 y 33). Diseño: docs/disenos/la-estancia-guarda-la-hora-del-toque.md.
-- barrera: quita líneas de private.submit_handover_do: a quién releva quien recibe lo dicen private.post_people y private.post_last_out, no el último papel.
-- barrera: quita líneas de private.track_turn: hasta cuándo estuvo alguien lo dice la estancia; ya no lo vuelve a sacar de las actas.
-- barrera: quita líneas de private.patrol_round_for: qué puesto tenía a esa hora lo dice la estancia.
-- barrera: quita líneas de private.post_stay_close: lo que entra tarde vuelve a cerrar una estancia ya terminada; por eso no pide que siga abierta.
-- barrera: quita líneas de private.is_relief_for: contra quien va en camino manda cuándo se supo, private.post_known_since.
-- barrera: quita líneas de private.cover_relieved_by: contra una llegada manda cuándo se supo, private.post_known_since.
-- barrera: quita líneas de private.handover_ends: contra una entrega manda cuándo se supo, private.post_known_since.
-- Primero las tablas de hechos: quien esté firmando un acta termina antes, o espera y entra con lo nuevo. Sin formarse: 2 segundos, y si no se
-- puede, las suelta y vuelve a intentar.
do $$
begin
  for i in 1..30 loop
    begin
      set local lock_timeout = '2s';
      lock table public.post_handovers, public.post_holder_ends, public.shift_events, public.post_stays in share row exclusive mode;
      set local lock_timeout = 0;
      return;
    exception when lock_not_available then perform pg_sleep(0.5); end;
  end loop;
  raise exception 'Las actas estuvieron ocupadas todo el tiempo: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

alter table public.post_stays add column known_since timestamptz, add column known_end timestamptz;
update public.post_stays set known_since = since, known_end = ended_at;
alter table public.post_stays alter column known_since set not null;
drop function private.post_stay_over(uuid, uuid, uuid, timestamptz);
create function private.post_taken_after(p_post uuid, p_guard uuid, p_at timestamptz) returns table(handover_id uuid, guard_id uuid, at timestamptz, known_at timestamptz)
 language sql stable security definer rows 1 set search_path to ''
as $function$
  -- Quién recibió este puesto después que esta persona, por la hora del toque [p_at] y no por la de entrada: hasta ahí llega lo suyo.
  -- Con cupo para más de uno, que otro reciba no saca a nadie: ahí lo dice private.handover_displace.
  select k.id, k.actor_id, coalesce(k.happened_at, k.created_at), k.created_at
    from public.site_posts sp
    join public.post_handovers k on k.post_id = sp.id and k.kind = 'reception' and k.actor_id <> p_guard and coalesce(k.happened_at, k.created_at) > p_at
   where sp.id = p_post and sp.guards_on_duty = 1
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
    -- Si se lo recibió otro: a la hora del toque de ese otro, salvo que sea anterior al suyo; ahí, cuando se supo.
    select case when n.reason = 'displaced' then 3 else 1 end as o, case when n.reason = 'displaced' and coalesce(k.happened_at, k.created_at) >= coalesce(r.happened_at, r.created_at)
                        then coalesce(k.happened_at, k.created_at) else n.ended_at end as at, n.reason, n.reception_id as ref, n.ended_at as known_at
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
CREATE OR REPLACE FUNCTION private.post_stay_open(p_reception uuid, p_cover uuid)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  insert into public.post_stays (company_id, site_id, post_id, guard_id, since, reception_id, cover_event, ended_at, reason, ended_ref, known_end, known_since)
  select st.company_id, st.id, sp.id, k.guard_id, k.since, p_reception, p_cover,
         case when o.at is not null then greatest(o.at, k.since) end, o.reason, o.ref, o.known_at, k.known
    from (select h.post_id, h.actor_id as guard_id, coalesce(h.happened_at, h.created_at) as since, h.created_at as known
            from public.post_handovers h where h.id = p_reception and h.kind = 'reception'
          union all
          select private.shift_post(c.shift_id), c.covered_by, coalesce(a.happened_at, a.created_at), a.created_at
            from public.shift_events c join public.shift_events a on a.ref_id = c.id and a.event = 'cover_arrived'
           where c.id = p_cover) k
    join public.site_posts sp on sp.id = k.post_id
    join public.sites st on st.id = sp.site_id
    left join lateral private.post_stay_over(sp.id, p_reception, p_cover, clock_timestamp()) o on true
   where k.guard_id is not null
$function$;
CREATE OR REPLACE FUNCTION private.post_stay_write()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_row jsonb := to_jsonb(new);
  v_guard uuid;
  v_at timestamptz;
begin
  v_guard := case tg_table_name
    when 'post_handovers' then (v_row ->> 'actor_id')::uuid
    when 'post_holder_ends' then (select h.actor_id from public.post_handovers h where h.id = (v_row ->> 'reception_id')::uuid)
    else (select c.covered_by from public.shift_events c where c.id = (v_row ->> 'ref_id')::uuid) end;
  perform private.post_stay_close(s.id, clock_timestamp()) from public.post_stays s where s.guard_id = v_guard and s.ended_at is null;
  if tg_table_name = 'post_handovers' and v_row ->> 'kind' = 'reception' then
    perform private.post_stay_open((v_row ->> 'id')::uuid, null);
  elsif tg_table_name = 'shift_events' and v_row ->> 'event' = 'cover_arrived' then
    perform private.post_stay_open(null, (v_row ->> 'ref_id')::uuid);
  end if;
  -- Un acta que entra tarde puede acortar lo que ya se había dado por terminado: lo de esa persona, o lo de quien tenía ese puesto.
  if tg_table_name = 'post_handovers' then
    v_at := coalesce((v_row ->> 'happened_at')::timestamptz, (v_row ->> 'created_at')::timestamptz);
    perform private.post_stay_close(s.id, clock_timestamp()) from public.post_stays s
      where s.since <= v_at and s.ended_at >= v_at and s.reception_id is not null and s.reception_id <> (v_row ->> 'id')::uuid
        and (s.guard_id = v_guard or v_row ->> 'kind' = 'reception' and s.post_id = (v_row ->> 'post_id')::uuid);
  end if;
  return null;
end $function$;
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
  -- Entró tarde y otro ya lo había recibido después: al que relevaron es a él, y no saca a nadie. Queda anotado para que su teléfono se lo diga.
  -- Sin aviso ni renglón de "no entregó": su entrega puede venir detrás.
  insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason, by_handover_id, by_guard_id, ended_at)
  select new.company_id, new.site_id, new.post_id, new.id, new.actor_id, 'displaced', t.handover_id, t.guard_id, new.created_at
    from private.post_taken_after(new.post_id, new.actor_id, coalesce(new.happened_at, new.created_at)) t;
  if found then return null; end if;
  select sp.guards_on_duty, sp.name into v_cupo, v_post from public.site_posts sp where sp.id = new.post_id;
  select pr.full_name into v_by from public.profiles pr where pr.id = new.actor_id;
  v_hm := private.hora(new.company_id, coalesce(new.happened_at, new.created_at));
  for o in
    select oc.reception_id, oc.guard_id, oc.since
      from private.post_people(new.post_id) oc
     where oc.reception_id is not null and oc.reception_id <> new.id and oc.guard_id <> new.actor_id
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
  v_prev public.post_handovers%rowtype;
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
    if exists (select 1 from private.post_people(p_post_id) oc where oc.reception_id is not null and oc.guard_id = v_uid) then
      null;
    elsif (select count(*) from private.post_people(p_post_id) oc where oc.reception_id is not null and oc.guard_id <> v_uid)
          >= v_post.guards_on_duty then
      v_no_delivery := true;
      select oc.guard_id into v_related from (select * from private.post_people(p_post_id) where reception_id is not null) oc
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
  if p_kind = 'reception' and v_post.guards_on_duty = 1 then
    -- A quién releva, y si le entregó, lo dice quién está y quién fue el último, no el último papel que entró: la entrega de quien ya no lo tenía no cuenta.
    select 'holds' as why, g.guard_id, g.since as at, null::uuid as ref into v_last from private.post_people(p_post_id) g where g.reception_id is not null;
    if not found then
      select l.why, l.guard_id, l.at, l.ref into v_last from (select true as covers union all select false) c cross join lateral private.post_last_out(p_post_id, c.covers) l
       where l.why <> 'cover' order by c.covers desc limit 1;  -- quien cubrió y se fue sin firmar no debe una entrega: cuenta el de antes
    end if;
    -- Si otro ya lo recibió después, esta acta entró tarde y no releva a nadie.
    if not exists (select 1 from private.post_taken_after(p_post_id, v_uid, coalesce(p_at, clock_timestamp()))) then
      v_no_delivery := coalesce(v_last.why <> 'delivered' and v_last.guard_id <> v_uid, false);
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
CREATE OR REPLACE FUNCTION private.track_turn(p_guard uuid, p_at timestamp with time zone, p_reception uuid DEFAULT NULL::uuid)
 RETURNS TABLE(reception_id uuid, guard_id uuid, company_id uuid, site_id uuid, post_id uuid, since timestamp with time zone, until timestamp with time zone, shift_end timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER ROWS 1
 SET search_path TO ''
AS $function$
  select h.id, h.actor_id, h.company_id, h.site_id, h.post_id, h.touch, h.until, s.ends_at
    from (select r.*, s.since as touch, s.ended_at as until from public.post_stays s join public.post_handovers r on r.id = s.reception_id
           where case when p_reception is not null then s.reception_id = p_reception else s.guard_id = p_guard and s.since <= p_at end
           order by s.since desc, r.created_at desc, r.id desc limit 1) h
    -- Su horario: el turno suyo o el que cubre en ese sitio, que ya empezó a esa hora y termina después de que recibió. El que empezó de último.
    left join lateral (
      select sh.ends_at from public.shifts sh
       where sh.site_id = h.site_id and not sh.cancelled and sh.starts_at <= p_at and sh.ends_at > h.touch
         and (sh.guard_id = h.actor_id
              or exists (select 1 from public.shift_events e where e.shift_id = sh.id and e.event = 'covered' and e.covered_by = h.actor_id))
       order by sh.starts_at desc limit 1) s on true
   where p_reception is not null or h.until is null or p_at < h.until
$function$;
CREATE OR REPLACE FUNCTION private.patrol_round_for(p_point uuid, p_person uuid, p_at timestamp with time zone, OUT round_id uuid, OUT otro_puesto text)
 RETURNS record
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_site uuid;
  v_margen uuid;
  v_exacto uuid;
begin
  select p.site_id into v_site from public.patrol_points p where p.id = p_point;
  select max(k.post_id::text) filter (where k.a = 1)::uuid, max(k.post_id::text) filter (where k.a = 2)::uuid into v_margen, v_exacto
    from (select q.a, (select s.post_id from public.post_stays s
                        where s.site_id = v_site and s.guard_id = p_person and s.reception_id is not null and s.since <= q.at
                          -- Al que relevaron sin que firmara su salida, el punto que toque todavía le cuenta a la ronda de ese puesto, como hoy.
                          and (s.ended_at is null or s.ended_at > q.at or s.reason not in ('delivered', 'moved'))
                        order by s.since desc limit 1) as post_id
            from (values (1, p_at + interval '5 minutes'), (2, p_at)) q(a, at)) k;
  select case when c.puede then c.id end, case when not c.puede then c.puesto end into round_id, otro_puesto
    from (select r.id, r.post_id, r.due_at, sp.name as puesto, a.ahora,
                 not r.zoned or r.post_id is null or a.ahora or coalesce(r.post_id = v_margen, false) as puede
            from public.patrol_rounds r
            left join public.site_posts sp on sp.id = r.post_id
           cross join lateral (select r.post_id is not null and exists (select 1 from private.patrol_people(v_site, r.post_id) x
                                                                         where x.person_id = p_person) as ahora) a
           where r.site_id = v_site and r.status in ('pending', 'missed')
             and r.due_at <= p_at and p_at <= r.expires_at + interval '5 minutes'
             and p_point in (select private.patrol_round_point_ids(r.id))) c
   order by c.puede desc, coalesce(c.post_id = v_exacto, false) desc, c.ahora desc, c.due_at desc, c.id
   limit 1;
end $function$;
CREATE OR REPLACE FUNCTION private.post_stay_close(p_stay uuid, p_at timestamp with time zone)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  update public.post_stays s set ended_at = greatest(q.at, s.since), reason = q.reason, ended_ref = q.ref, known_end = q.known_at
    from (select z.id, o.at, o.reason, o.ref, o.known_at
            from public.post_stays z
            cross join lateral private.post_stay_over(z.post_id, z.reception_id, z.cover_event, p_at) o
           where z.id = p_stay) q
   where s.id = q.id
$function$;
CREATE OR REPLACE FUNCTION private.post_need(p_post uuid, p_ask text DEFAULT 'alert'::text)
 RETURNS TABLE(manned boolean, needs boolean, red boolean, empty_since timestamp with time zone, red_at timestamp with time zone, tells boolean, reason text, guard_id uuid, since timestamp with time zone, alert_at timestamp with time zone, key uuid, detail text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER ROWS 1
 SET search_path TO ''
AS $function$
declare
  p record;
  x record;
  v_who text;
  v_long boolean;
  v_open timestamptz;
  v_red timestamptz;
begin
  -- Qué se pregunta. 'hours': solo si pide guarda [needs]; lo demás no se mira. 'alert': lo que usa la alerta. 'screen': además desde cuándo
  -- pide guarda y no lo tiene [empty_since], a qué hora toca el rojo [red_at] y si ya tocó [red]; a los otros dos les salen vacíos.
  if p_ask is null or p_ask not in ('hours', 'alert', 'screen') then raise exception 'post_need: pregunta desconocida: %', p_ask using errcode = '22023'; end if;
  select sp.id, sp.site_id, sp.name, coalesce(sp.shift_hours, 12) as shift_hours, st.company_id into p
    from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
   where sp.id = p_post and sp.active;
  if not found then needs := private.post_needs_guard(p_post); manned := false; tells := false; return next; return; end if;
  needs := private.post_needs_guard(p_post);
  -- Quien solo pregunta por el horario [p_ask = 'hours'] ya tiene su respuesta: lo que sigue puede sumar motivos para pedir guarda, no quitarlos.
  if needs and p_ask = 'hours' then return next; return; end if;
  -- El que cuenta; si nadie cuenta, el que sigue anotado en el puesto pero ya no está: lo tenía sin entregar, o lo cubría.
  select g.counts, case when g.event_id is null then 'gone' else 'cover' end as why, g.guard_id as who,
         case when g.event_id is null then greatest(g.gone_since, g.since) else g.gone_since end as at, coalesce(g.reception_id, g.event_id) as ref,
         g.shift_id as shift, g.outside as outside, g.ends_at as ends, g.scheduled as sched
    into x from private.post_people(p_post) g where g.counts or g.event_id is null or g.gone_since is not null
   order by g.counts desc, 4 desc limit 1;
  manned := coalesce(x.counts, false);
  if manned then tells := false; return next; return; end if;

  select q.* into x from (
    select x.why, x.who, x.at, x.ref, x.shift, x.outside, x.ends, x.sched where x.why is not null
    union all
    -- El último que estuvo y por qué dejó de estar.
    select u.why, u.guard_id, u.at, u.ref, u.shift_id, false, null, false from private.post_last_out(p_post, true) u
  ) q order by q.at desc limit 1;
  if not found then
    -- Nunca ha entrado nadie (un puesto nuevo). Con un turno cargado que ya empezó, está vacío desde la hora de ese turno, igual que
    -- cualquier otro (R19): el primer día de un sitio no espera a los 30 min de "no inició turno". Sin turno cargado no hay a quién
    -- esperar: lo dice private.post_no_shift ("Puesto sin turno programado").
    select 'never'::text as why, sh.guard_id as who, sh.starts_at as at, sh.id as ref, sh.id as shift, false as outside, null::timestamptz as ends, true as sched
      into x
      from public.shifts sh
     where sh.site_id = p.site_id and not sh.cancelled and sh.starts_at <= now() and sh.ends_at > now() and private.shift_post(sh.id) = p_post
     order by sh.starts_at limit 1;
  end if;

  -- ¿Pide guarda? Desde hace 5 min: el que entra a las 6:00 no tiene la roja encima a las 6:00.
  -- El turno que se cubría pide guarda hasta que termina, salvo que la administración lo haya cancelado (el de "Cobertura:" lo
  -- cancela el sistema al irse quien cubre: eso no dice que el puesto ya no necesite a nadie).
  v_long := needs and private.post_needs_guard(p_post, now() - interval '5 minutes');
  tells := x.why is not null
           and (v_long or x.why = 'cover' and exists (select 1 from public.shifts sh where sh.id = x.shift and now() < sh.ends_at
                                                         and (not sh.cancelled or sh.is_cover)));
  needs := needs or tells;
  if not needs then return next; return; end if;
  reason := x.why;  -- vacío: nunca entró nadie y no tiene turno cargado
  -- A qué hora le toca el rojo: a los 5 min de quedar solo. Al que se fue sin entregar o ya no responde por el puesto no se le suman:
  -- private.post_people ya esperó para decirlo. De aquí salen la hora de la alerta y la de la pantalla.
  -- Si eso se supo tarde (sin señal), los 5 min corren desde que se supo: el dato del relevo puede venir detrás.
  -- De quien cubría no: que se fue se supo por su teléfono, y private.post_people ya esperó.
  v_red := case when x.why in ('gone', 'ended') then x.at
                when x.why = 'cover' then x.at + interval '5 minutes'
                else greatest(x.at, (select max(s.known_end) from public.post_stays s where s.post_id = p_post and s.guard_id = x.who and s.ended_at = x.at)) + interval '5 minutes' end;
  -- Desde cuándo pide guarda sin parar: solo para la pantalla, porque la alerta no lo usa. Un hueco de menos de 5 min entre dos
  -- turnos no lo corta, y lo anterior al último que estuvo no cambia nada. Se mira una semana de horario y de turnos (el horario se repite
  -- cada semana), más el turno en curso, dure lo que dure.
  if p_ask = 'screen' then
    select c.at into v_open from (
      select sh.starts_at as at from public.shifts sh
       where sh.site_id = p.site_id and not sh.cancelled and (sh.post_id is null or sh.post_id = p_post)
         and sh.starts_at <= now() and (sh.starts_at > now() - interval '8 days' or sh.ends_at > now())
      union all
      -- El que pide guarda las 24 horas solo puede empezar a medianoche, si el día anterior no estaba en su horario.
      select (d.d::date + case when sp.cover_from = sp.cover_to then time '00:00' else sp.cover_from end) at time zone private.photo_tz()
        from public.site_posts sp
       cross join lateral generate_series((now() at time zone private.photo_tz())::date - 7, (now() at time zone private.photo_tz())::date, interval '1 day') d(d)
       where sp.id = p_post) c
     where c.at <= now() and c.at > coalesce(x.at, '-infinity')
       and not private.post_needs_guard(p_post, c.at - interval '5 minutes') and private.post_needs_guard(p_post, c.at)
     order by c.at desc limit 1;
    empty_since := greatest(x.at, v_open);
    red_at := greatest(v_red, v_open + interval '5 minutes');
    red := coalesce(red_at <= now(), v_long);  -- sin hora: lleva solo más de lo que se mira
  end if;
  if not tells then return next; return; end if;

  guard_id := x.who; since := x.at; alert_at := v_red;
  select pr.full_name into v_who from public.profiles pr where pr.id = x.who;
  if x.why = 'cover' then
    key := md5(x.ref::text || '|left|' || extract(epoch from x.at)::text)::uuid;
    detail := p.name || ': ' || coalesce(v_who, 'quien cubría') || ' lo cubría y ya no está desde las ' || private.hora(p.company_id, x.at)
              || '. No ha llegado el relevo.';
  elsif x.why = 'delivered' then
    key := md5(x.ref::text || '|empty')::uuid;
    detail := p.name || ': se entregó a las ' || private.hora(p.company_id, x.at) || ' y nadie lo ha recibido.';
  elsif x.why = 'never' then
    key := md5(x.ref::text || '|never')::uuid;
    detail := p.name || ': el turno empezó a las ' || private.hora(p.company_id, x.at) || ' y nadie ha recibido el puesto.';
  elsif x.why = 'moved' then
    key := md5(x.ref::text || '|moved')::uuid;
    detail := p.name || ': ' || coalesce(v_who, 'el guarda') || ' recibió otro puesto a las ' || private.hora(p.company_id, x.at)
              || ' y no entregó este. Nadie tiene el puesto.';
  elsif x.why = 'gone' and x.ends <= now() then
    -- Solo la alerta le da al relevo 5 min desde la hora de salida; el puesto que ya estaba en rojo no baja a naranja por eso.
    alert_at := greatest(x.ends, x.at) + interval '5 minutes';
    key := md5(x.ref::text || '|left')::uuid;
    detail := p.name || ': ' || coalesce(v_who, 'el guarda')
              || case when x.sched then ' terminó su turno (' else ' pasó las ' || p.shift_hours || ' horas del puesto (' end
              || private.hora(p.company_id, x.ends) || '), no entregó y ' || private.gone_text(p.company_id, x.outside, x.at) || '. Nadie tiene el puesto.';
  elsif x.why = 'gone' then
    -- A mitad de turno (post_guards ya esperó el tiempo rojo de "fuera del puesto") o con la recepción vencida.
    alert_at := now();
    key := md5(x.ref::text || '|out|' || extract(epoch from x.at)::bigint::text)::uuid;
    detail := p.name || ': ' || coalesce(v_who, 'el guarda') || ' ' || private.gone_text(p.company_id, x.outside, x.at)
              || ' y no entregó el puesto. Nadie tiene el puesto.';
  elsif x.why = 'ended' then
    key := md5(x.ref::text || '|left')::uuid;
    detail := p.name || ': ' || coalesce((select rtrim(n.note, '.') from public.post_holder_ends n where n.reception_id = x.ref),
                                         coalesce(v_who, 'el guarda') || ' ya no tiene el puesto') || '. Nadie tiene el puesto.';
  else
    key := md5(x.ref::text || '|empty')::uuid;
    detail := p.name || ': nadie lo ha recibido desde las ' || private.hora(p.company_id, x.at) || '.';
  end if;
  return next;
end $function$;
create function private.post_known_since(p_post uuid, p_guard uuid) returns timestamptz
 language sql stable security definer set search_path to ''
as $function$
  -- Desde cuándo SABE el sistema que esta persona tiene este puesto sin soltarlo. Para comparar con una alerta o con quien va en camino: un dato que
  -- entra tarde también las termina. Para decir desde cuándo está, la hora es private.post_people.held_since.
  select min(r.known_since) from public.post_stays s join public.post_stays r on r.post_id = s.post_id and r.guard_id = s.guard_id and r.reception_id is not null and r.since <= s.since
   where s.post_id = p_post and s.guard_id = p_guard and s.ended_at is null and s.reception_id is not null
     and not exists (select 1 from public.post_stays z where z.post_id = s.post_id and z.guard_id = s.guard_id and z.reception_id is not null
                        and z.since >= r.since and z.since < s.since and z.reason is distinct from 'renewed')
$function$;
CREATE OR REPLACE FUNCTION private.is_relief_for(p_guard uuid, p_post uuid, p_start timestamp with time zone, p_cover_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- Es relevo si lo tiene desde que podía llegar a ese turno. Contra quien va en camino [p_cover_at] manda cuándo se supo: un dato que entra tarde también lo releva.
  select coalesce((select coalesce(g.held_since, g.since) >= private.arrival_from(p_start)
                          and (p_cover_at is null or coalesce(private.post_known_since(p_post, p_guard), g.since) >= p_cover_at)
                     from private.post_people(p_post) g where g.guard_id = p_guard order by g.reception_id is null, g.since limit 1), false)
$function$;
CREATE OR REPLACE FUNCTION private.cover_relieved_by(p_event uuid, p_guard uuid, p_post uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((
    select (not coalesce(sh.cancelled, false) or ar.happened_at is not null)
           -- Ya está en el sitio: lo releva quien llega al puesto después que él, a la hora que sea.
           -- Va en camino: lo releva quien sirve de relevo para ese turno (private.is_relief_for), mientras no haya terminado.
       and (ar.happened_at is not null and (p_post is null or private.post_known_since(p_post, p_guard) >= ar.happened_at)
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
$function$;
CREATE OR REPLACE FUNCTION private.handover_ends(a alerts, p_h post_handovers)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select a.source in ('relief', 'late_start') and a.post_id = p_h.post_id and p_h.kind in ('reception', 'delivery')
     and case when p_h.kind = 'reception' and private.case_post_empty(a) then true
                -- El anterior sigue en el puesto: el relevo es otra persona, no él mismo recibiendo otra vez.
                when p_h.kind = 'reception' and private.case_needs_guard(a) then coalesce(private.post_known_since(p_h.post_id, p_h.actor_id) >= p_h.created_at, true)
                when a.source <> 'relief' or a.kind <> 'puesto_no_entregado' and not private.case_post_empty(a) then false
                else exists (
                  select 1 from public.post_handovers h
                    cross join lateral (values (md5(h.id::text || '|noentrego')::uuid), (md5(h.id::text || '|left')::uuid),
                                               (md5(h.id::text || '|left2')::uuid)) k(key)
                   where h.post_id = p_h.post_id and h.kind = 'reception' and h.created_at > now() - interval '15 days'
                     and (h.actor_id = p_h.actor_id) = (p_h.kind = 'delivery')
                     and (a.source_id = k.key
                          or exists (select 1 from public.alert_merged g
                                      where g.case_alert = a.id and g.source = 'relief' and g.source_id = k.key))) end
$function$;
CREATE OR REPLACE FUNCTION private.post_manned_since(p_post uuid, p_guard uuid, p_at timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.post_stays s where s.post_id = p_post and s.known_since > p_at)
      or exists (select 1 from public.site_posts sp join public.guard_presence g on g.site_id = sp.site_id
                  where sp.id = p_post and g.guard_id = p_guard and g.outside_since > p_at)
      -- Quien cubre también puede haber vuelto y salido otra vez.
      or exists (select 1 from private.post_people(p_post) c where c.inside_at > p_at)
      or (select count(*) >= 3 from public.guard_beats b join public.site_posts sp on sp.id = p_post and sp.site_id = b.site_id
           where b.guard_id = p_guard and b.received_at > p_at and b.inside_site)
$function$;
revoke all on function private.post_stay_over(uuid, uuid, uuid, timestamptz), private.post_known_since(uuid, uuid), private.post_taken_after(uuid, uuid, timestamptz) from public, anon, authenticated, service_role;
alter trigger trg_handover_displace on public.post_handovers rename to b_handover_displace;

-- Las estancias que ya existen toman la hora de sus propias actas. Solo cambian desde cuándo y hasta cuándo: cómo terminó cada una y cuándo se supo quedan igual.
update public.post_stays s set since = k.since
  from (select z.id, coalesce(h.happened_at, h.created_at, a.happened_at, a.created_at) as since
          from public.post_stays z left join public.post_handovers h on h.id = z.reception_id
          left join public.shift_events a on a.ref_id = z.cover_event and a.event = 'cover_arrived') k
 where k.id = s.id and k.since is not null and k.since <> s.since;
update public.post_stays s set ended_at = k.at
  from (select z.id, greatest(o.at, z.since) as at, o.reason, o.ref from public.post_stays z
          cross join lateral private.post_stay_over(z.post_id, z.reception_id, z.cover_event, clock_timestamp()) o where z.ended_at is not null) k
 where k.id = s.id and k.reason = s.reason and k.ref is not distinct from s.ended_ref and k.at <> s.ended_at;
