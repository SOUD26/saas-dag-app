-- Varios guardas por puesto (cupo) y "Cambiar de puesto" sin cerrar el turno.
--
-- Antes: "quién tiene el puesto" era SOLO la última recepción de cada puesto. Si el puesto pedía 2 guardas,
-- el segundo en recibir borraba al primero en silencio, y el teléfono del primero seguía diciendo que lo tenía.
-- Ahora:
--   * cada guarda tiene UN puesto a la vez (su último movimiento en el sitio),
--   * cada puesto admite hasta su cupo (site_posts.guards_required, mínimo 1). Cupo 1 = igual que antes,
--   * recibir un puesto lleno se permite (el saliente pudo irse sin entregar), pero queda escrito a quién se
--     reemplazó (tabla post_holder_ends, solo agregar), se anota en la bitácora y el reemplazado recibe aviso,
--   * "Cambiar de puesto" (rotate_post) = entrega del viejo + recepción del nuevo en un paso: no marca el turno
--     como entregado.
-- record_handover y submit_handover conservan su firma: los teléfonos con la app vieja siguen funcionando.

-- ---------- 1. Quién dejó de tener un puesto sin entregarlo (solo agregar) ----------
create table if not exists public.post_holder_ends (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  post_id uuid not null references public.site_posts(id) on delete cascade,
  reception_id uuid not null unique references public.post_handovers(id) on delete cascade,
  guard_id uuid references public.profiles(id) on delete set null,
  reason text not null check (reason in ('displaced')),
  by_handover_id uuid references public.post_handovers(id) on delete set null,
  by_guard_id uuid references public.profiles(id) on delete set null,
  ended_at timestamptz not null default now()
);
create index if not exists post_holder_ends_guard_idx on public.post_holder_ends (guard_id, ended_at desc);
alter table public.post_holder_ends enable row level security;
revoke all on public.post_holder_ends from anon, authenticated;

-- ---------- 2. Marca de rotación en el acta (la pone rotate_post; por defecto no) ----------
alter table public.post_handovers
  add column if not exists rotation boolean not null
  default (coalesce(current_setting('app.rotation', true), '') = 'on');

create index if not exists post_handovers_site_actor_idx
  on public.post_handovers (site_id, actor_id, created_at desc) where kind in ('reception', 'delivery');

-- ---------- 3. Quién ocupa un puesto (incluye recepciones viejas: sirven para saber a quién se reemplaza) ----------
-- Una recepción ocupa el puesto si es el último movimiento de ese guarda en el sitio (no entregó ni pasó a
-- otro puesto), es de los últimos 15 días y nadie lo reemplazó.
create or replace function private.post_occupants(p_post uuid)
returns table (reception_id uuid, guard_id uuid, since timestamptz)
language sql stable security definer set search_path = '' as $$
  select l.id, l.actor_id, l.created_at
    from public.site_posts sp
    cross join lateral (
      select distinct on (h.actor_id) h.id, h.post_id, h.kind, h.actor_id, h.created_at
        from public.post_handovers h
       where h.site_id = sp.site_id and h.kind in ('reception', 'delivery') and h.actor_id is not null
         and h.created_at > now() - interval '15 days'
       order by h.actor_id, h.created_at desc, h.id desc) l
   where sp.id = p_post and l.post_id = p_post and l.kind = 'reception'
     and not exists (select 1 from public.post_holder_ends e where e.reception_id = l.id)
   order by l.created_at desc, l.id desc
$$;
revoke all on function private.post_occupants(uuid) from public, anon, authenticated;

-- ---------- 4. Quién tiene el puesto AHORA (una sola regla para tablero, Pedir foto, pánico y teléfono) ----------
create or replace function private.post_holders(p_site uuid)
returns table(post_id uuid, post_name text, guard_id uuid, since timestamptz, stale boolean)
language sql stable security definer set search_path to '' as $$
  select x.post_id, x.name, x.actor_id, x.created_at,
         (x.created_at <= now() - make_interval(hours => greatest(14, coalesce(x.shift_hours, 12) + 2))
          and not exists (select 1 from public.shifts sh
                           where sh.guard_id = x.actor_id and sh.site_id = p_site and not coalesce(sh.cancelled, false)
                             and now() between sh.starts_at and sh.ends_at))
    from (select l.id, l.post_id, l.actor_id, l.created_at, sp.name, sp.shift_hours,
                 greatest(1, sp.guards_required) as cupo,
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
$$;
revoke all on function private.post_holders(uuid) from public, anon, authenticated;

-- La lista del sitio también dice el id del puesto (para agruparla por puesto en pantalla).
create or replace function private.site_on_duty(p_site uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'post', h.post_name, 'post_id', h.post_id, 'guard_id', h.guard_id, 'name', p.full_name, 'phone', p.phone,
           'since', h.since, 'duty', private.guard_duty(p_site, h.guard_id, h.since),
           'shift_state', private.shift_state(private.shift_for(h.guard_id, p_site, now())) ->> 'state')
         order by h.post_name, h.since), '[]'::jsonb)
    from private.post_holders(p_site) h
    left join public.profiles p on p.id = h.guard_id
   where not h.stale
$$;
revoke all on function private.site_on_duty(uuid) from public, anon, authenticated;

-- ---------- 5. Recibir un puesto lleno: se reemplaza al que lleva más tiempo, sin silencio ----------
create or replace function private.handover_displace() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_cupo int;
  v_post text;
  v_by text;
  v_hm text;
  o record;
begin
  if new.kind <> 'reception' or new.actor_id is null then return null; end if;
  select greatest(1, sp.guards_required), sp.name into v_cupo, v_post from public.site_posts sp where sp.id = new.post_id;
  select pr.full_name into v_by from public.profiles pr where pr.id = new.actor_id;
  v_hm := to_char(new.created_at at time zone private.photo_tz(), 'HH24:MI');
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
end $$;
revoke all on function private.handover_displace() from public, anon, authenticated;
drop trigger if exists trg_handover_displace on public.post_handovers;
create trigger trg_handover_displace after insert on public.post_handovers
  for each row execute function private.handover_displace();

-- ---------- 6. Recepción en un puesto con cupo mayor a 1: llenar un lugar libre no es "relevo sin entrega" ----------
-- Con cupo 1 la comparación queda exactamente como antes.
do $mig$
declare d text;
  v_old text := $o$  select * into v_prev from public.post_handovers
   where post_id = p_post_id order by created_at desc, id desc limit 1;
  if found and p_kind = 'reception' then$o$;
  v_new text := $n$  if p_kind = 'reception' and greatest(1, v_post.guards_required) > 1 then
    -- Cupo mayor a 1: si ya lo tiene, nada; si está lleno, reemplaza al que lleva más tiempo (sin entrega);
    -- si hay lugar libre, se compara con la última entrega del puesto.
    if exists (select 1 from private.post_occupants(p_post_id) oc where oc.guard_id = v_uid) then
      null;
    elsif (select count(*) from private.post_occupants(p_post_id) oc where oc.guard_id <> v_uid)
          >= greatest(1, v_post.guards_required) then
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
  if found and p_kind = 'reception' and greatest(1, v_post.guards_required) = 1 then$n$;
begin
  d := pg_get_functiondef('public.submit_handover(uuid, text, jsonb, text, uuid, uuid, boolean, double precision, double precision)'::regprocedure);
  if position('private.post_occupants' in d) = 0 then
    if position(v_old in d) = 0 then raise exception 'submit_handover cambió: revisar a mano'; end if;
    d := replace(d, v_old, v_new);
    execute d;
  end if;
end $mig$;

-- ---------- 7. La rotación no es fin de turno ----------
create or replace function private.shift_events_from_handover() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_at timestamptz := coalesce(new.happened_at, new.created_at);
begin
  begin
    if coalesce(new.rotation, false) then
      null;  -- cambió de puesto dentro del mismo sitio: el turno sigue igual
    elsif new.actor_id is not null and new.kind = 'reception' then
      perform private.shift_apply(private.shift_for(new.actor_id, new.site_id, v_at), 'arrival', 'handover', v_at,
                                  new.actor_id, null, null, new.id, new.actor_id, new.site_id);
    elsif new.actor_id is not null and new.kind = 'delivery' then
      perform private.shift_apply(private.shift_for(new.actor_id, new.site_id, v_at, interval '4 hours'), 'delivered', 'handover', v_at,
                                  new.actor_id, null, null, new.id, new.actor_id, new.site_id);
    end if;
  exception when others then
    raise warning 'shift_events_from_handover: %', sqlerrm;
  end;
  return null;
end $$;
revoke all on function private.shift_events_from_handover() from public, anon, authenticated;

-- ---------- 8. "Puesto sin guarda": solo si de verdad quedó sin nadie ----------
do $mig$
declare d text;
  v_old text := $o$and not exists (select 1 from public.shift_coverages sc
                       where sc.post_id = p.id and sc.ended_at is null and sc.kind = 'supervisor') then$o$;
  v_new text := $n$and not exists (select 1 from public.shift_coverages sc
                       where sc.post_id = p.id and sc.ended_at is null and sc.kind = 'supervisor')
       and not exists (select 1 from private.post_holders(p.site_id) hh where hh.post_id = p.id) then$n$;
begin
  d := pg_get_functiondef('private.relief_tick()'::regprocedure);
  if position('private.post_holders(p.site_id) hh' in d) = 0 then
    if position(v_old in d) = 0 then raise exception 'relief_tick cambió: revisar a mano'; end if;
    d := replace(d, v_old, v_new);
    execute d;
  end if;
end $mig$;

-- ---------- 9. Cambiar de puesto (guarda): entrega el viejo y recibe el nuevo en un solo paso ----------
-- Si ya no tenía el puesto viejo (lo reemplazaron mientras estaba sin señal), solo recibe el nuevo.
-- Repetirlo con el mismo p_client_id no duplica nada (la cola del teléfono reintenta).
create or replace function public.rotate_post(
  p_client_id uuid,
  p_from_post uuid,
  p_from_items jsonb,
  p_to_post uuid,
  p_to_items jsonb,
  p_orders_seen boolean default false,
  p_shift_id uuid default null,
  p_lat double precision default null,
  p_lng double precision default null,
  p_happened_at timestamptz default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_to_client uuid;
  v_from_site uuid;
  v_to_site uuid;
  d record;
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
                                                null, null, p_shift_id, false, p_lat, p_lng, p_happened_at);
    v_delivered := true;
  end if;
  select * into r from public.record_handover(v_to_client, p_to_post, 'reception', coalesce(p_to_items, '[]'::jsonb),
                                              null, null, p_shift_id, p_orders_seen, p_lat, p_lng, p_happened_at);
  perform set_config('app.rotation', 'off', true);

  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  select gen_random_uuid(), sp.company_id, sp.site_id, p_to_post, v_uid, pr.full_name, 'Guarda', 'relevo',
         coalesce(pr.full_name, 'El guarda') || ' cambió de puesto: '
         || coalesce((select name from public.site_posts where id = p_from_post), 'sin puesto') || ' → ' || sp.name
         || case when p_from_post is not null and not v_delivered then ' (el puesto anterior ya lo tenía otro guarda)' else '' end,
         coalesce(private.device_time(p_happened_at), now())
    from public.site_posts sp left join public.profiles pr on pr.id = v_uid
   where sp.id = p_to_post;

  return jsonb_build_object(
    'delivery', case when v_delivered then jsonb_build_object('id', d.r_id, 'result', d.r_result, 'severity', d.r_severity, 'detail', d.r_detail) end,
    'reception', jsonb_build_object('id', r.r_id, 'result', r.r_result, 'severity', r.r_severity, 'detail', r.r_detail),
    'delivered', v_delivered);
end $$;
revoke all on function public.rotate_post(uuid, uuid, jsonb, uuid, jsonb, boolean, uuid, double precision, double precision, timestamptz) from public, anon;
grant execute on function public.rotate_post(uuid, uuid, jsonb, uuid, jsonb, boolean, uuid, double precision, double precision, timestamptz) to authenticated;

-- ---------- 10. Teléfono del guarda: por qué perdió el puesto, y cuántos hay en cada puesto ----------
-- Lo último que le pasó: lo reemplazaron y desde entonces no ha movido nada en ese sitio.
create or replace function private.guard_duty_lost(p_guard uuid)
returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('post_id', e.post_id, 'post', sp.name, 'site_id', e.site_id,
                            'by', pr.full_name, 'at', e.ended_at)
    from public.post_holder_ends e
    join public.site_posts sp on sp.id = e.post_id
    left join public.profiles pr on pr.id = e.by_guard_id
   where e.guard_id = p_guard and e.ended_at > now() - interval '14 hours'
     and not exists (select 1 from public.post_handovers h
                      where h.actor_id = p_guard and h.site_id = e.site_id and h.kind in ('reception', 'delivery')
                        and h.created_at > e.ended_at)
   order by e.ended_at desc
   limit 1
$$;
revoke all on function private.guard_duty_lost(uuid) from public, anon, authenticated;

do $mig$
declare d text;
begin
  d := pg_get_functiondef('public.guard_context()'::regprocedure);
  if position('private.guard_duty_lost' in d) = 0 then
    if position('''duty'', private.guard_duty_now(v_uid),' in d) = 0 then raise exception 'guard_context cambió: revisar a mano'; end if;
    d := replace(d, '''duty'', private.guard_duty_now(v_uid),',
                    '''duty'', private.guard_duty_now(v_uid), ''duty_lost'', private.guard_duty_lost(v_uid),');
    execute d;
  end if;
end $mig$;

-- Puestos del sitio con su cupo y quiénes están ahora (para elegir puesto). Lo ven los guardas del sitio,
-- su supervisor y el administrador.
create or replace function public.post_occupancy(p_site uuid)
returns table (post_id uuid, post_name text, cupo int, guards jsonb)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not coalesce(private.sees_site(p_site), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return query
    select sp.id, sp.name, greatest(1, sp.guards_required)::int,
           coalesce((select jsonb_agg(jsonb_build_object('guard_id', h.guard_id, 'name', pr.full_name, 'since', h.since)
                                      order by h.since)
                       from private.post_holders(p_site) h
                       left join public.profiles pr on pr.id = h.guard_id
                      where h.post_id = sp.id and not h.stale), '[]'::jsonb)
      from public.site_posts sp
     where sp.site_id = p_site and sp.active
     order by sp.sort_order, sp.name;
end $$;
revoke all on function public.post_occupancy(uuid) from public, anon;
grant execute on function public.post_occupancy(uuid) to authenticated;
