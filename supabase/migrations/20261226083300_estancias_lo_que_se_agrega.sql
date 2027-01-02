-- Quién está en cada puesto, guardado. 1 de 2: solo agrega; nada la usa todavía. La que sigue, 20261226083700, empieza a escribir.
-- Diseño: docs/disenos/estancias-en-el-puesto.md. Nadie la lee aún para decidir: alarma, tarjeta, SOS y fotos siguen como hoy.

-- Se forma en la fila menos de un segundo (la base busca choques al segundo), suelta todo, deja pasar a los demás y vuelve a intentar.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  for i in 1..40 loop
    begin
      perform set_config('lock_timeout', '150ms', true);  -- cuenta por cada tabla, no en total
      lock table public.companies, public.sites, public.site_posts, public.profiles, public.post_handovers, public.shift_events
        in share row exclusive mode;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then null;
    end;
    perform pg_sleep(1);
  end loop;
  raise exception 'Las tablas de los puestos siguieron ocupadas: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

create table public.post_stays (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies (id) on delete cascade,
  site_id uuid not null references public.sites (id) on delete cascade,
  post_id uuid not null references public.site_posts (id) on delete cascade,
  guard_id uuid not null references public.profiles (id) on delete cascade,
  reception_id uuid references public.post_handovers (id) on delete cascade,  -- lo TIENE: el acta con que lo recibió
  cover_event uuid references public.shift_events (id) on delete cascade,     -- lo CUBRE: su envío o su "voy"
  since timestamptz not null,
  ended_at timestamptz,
  reason text check (reason in ('delivered', 'moved', 'renewed', 'displaced', 'deactivated', 'abandoned', 'admin_closed',
                                'received', 'cover_left', 'cover_relieved')),
  ended_ref uuid,
  check (num_nonnulls(reception_id, cover_event) = 1),
  check ((ended_at is null) = (reason is null) and ended_at >= since)
);
comment on table public.post_stays is 'Quién estuvo en cada puesto, desde cuándo, hasta cuándo y por qué terminó. Una fila por acta de recibir (lo tiene) o por llegada a cubrir (lo cubre).';
comment on column public.post_stays.ended_ref is 'El hecho que la terminó: el acta, el cierre del turno o la salida de la cobertura.';
create unique index post_stays_one_held on public.post_stays (guard_id) where ended_at is null and reception_id is not null;
create unique index post_stays_reception on public.post_stays (reception_id) where reception_id is not null;
create unique index post_stays_cover on public.post_stays (cover_event) where cover_event is not null;
create index post_stays_guard on public.post_stays (guard_id, since desc);
create index post_stays_post on public.post_stays (post_id, ended_at desc);
alter table public.post_stays enable row level security;
revoke all on public.post_stays from public, anon, authenticated, service_role;

-- LA DUEÑA: ¿ya terminó?, ¿a qué hora y por qué? Mira solo los hechos anotados, nunca lo que esté guardado: por eso da lo mismo en qué
-- orden entraron, y lo mismo al escribir que al volver a cargar. Sin fila = sigue ahí.
create function private.post_stay_over(p_post uuid, p_reception uuid, p_cover uuid, p_at timestamptz)
returns table (at timestamptz, reason text, ref uuid)
language sql stable security definer rows 1 set search_path to ''
as $$
  select x.at, x.reason, x.ref from (
    -- Lo TIENE hasta que se lo cierran, entrega en ese sitio o recibe cualquier puesto.
    select 1 as o, n.ended_at as at, n.reason, n.reception_id as ref
      from public.post_holder_ends n where n.reception_id = p_reception
    union all
    select 2, z.created_at,
           case when z.kind = 'delivery' then 'delivered' when z.post_id = p_post then 'renewed' else 'moved' end, z.id
      from public.post_handovers r
      cross join lateral (
        select h.* from public.post_handovers h
         where h.actor_id = r.actor_id and (h.created_at, h.id) > (r.created_at, r.id)
           and (h.kind = 'reception' or h.kind = 'delivery' and h.site_id = r.site_id)
         order by h.created_at, h.id limit 1) z
     where r.id = p_reception
    union all
    -- Lo CUBRE hasta que se va o lo relevan, firma un acta después de haber tocado "Llegué" (recibe cualquier puesto o entrega ese),
    -- o pasan 12 h del turno.
    select 1, f.created_at, case when f.actor_id = c.covered_by then 'cover_left' else 'cover_relieved' end, f.id
      from public.shift_events f join public.shift_events c on c.id = f.ref_id
     where f.ref_id = p_cover and f.event = 'cover_ended'
    union all
    select 2, z.created_at, case when z.kind = 'delivery' then 'delivered' else 'received' end, z.id
      from public.shift_events a join public.shift_events c on c.id = a.ref_id
      cross join lateral (
        select h.* from public.post_handovers h
         where h.actor_id = c.covered_by and h.created_at >= a.happened_at
           and (h.kind = 'reception' or h.kind = 'delivery' and h.post_id = p_post)
         order by h.created_at, h.id limit 1) z
     where a.ref_id = p_cover and a.event = 'cover_arrived'
    union all
    select 3, sh.ends_at + interval '12 hours', 'abandoned', c.id
      from public.shift_events c join public.shifts sh on sh.id = c.shift_id
     where c.id = p_cover and sh.ends_at + interval '12 hours' <= p_at) x
   order by x.at, x.o limit 1
$$;

-- Le pregunta a la dueña por una estancia abierta y, si terminó, lo anota.
create function private.post_stay_close(p_stay uuid, p_at timestamptz) returns void
language sql security definer set search_path to ''
as $$
  update public.post_stays s set ended_at = greatest(q.at, s.since), reason = q.reason, ended_ref = q.ref
    from (select z.id, o.at, o.reason, o.ref
            from public.post_stays z
            cross join lateral private.post_stay_over(z.post_id, z.reception_id, z.cover_event, p_at) o
           where z.id = p_stay and z.ended_at is null) q
   where s.id = q.id and s.ended_at is null
$$;

-- Anota la estancia de un acta de recibir o de una llegada a cubrir, con lo que la dueña diga: si entró tarde y ya terminó, nace terminada.
create function private.post_stay_open(p_reception uuid, p_cover uuid) returns void
language sql security definer set search_path to ''
as $$
  insert into public.post_stays (company_id, site_id, post_id, guard_id, since, reception_id, cover_event, ended_at, reason, ended_ref)
  select st.company_id, st.id, sp.id, k.guard_id, k.since, p_reception, p_cover,
         case when o.at is not null then greatest(o.at, k.since) end, o.reason, o.ref
    from (select h.post_id, h.actor_id as guard_id, h.created_at as since
            from public.post_handovers h where h.id = p_reception and h.kind = 'reception'
          union all
          select private.shift_post(c.shift_id), c.covered_by, a.created_at
            from public.shift_events c join public.shift_events a on a.ref_id = c.id and a.event = 'cover_arrived'
           where c.id = p_cover) k
    join public.site_posts sp on sp.id = k.post_id
    join public.sites st on st.id = sp.site_id
    left join lateral private.post_stay_over(sp.id, p_reception, p_cover, clock_timestamp()) o on true
   where k.guard_id is not null
$$;

-- Los hechos de una misma persona entran de uno en uno: dos en el mismo segundo no se verían entre sí. Se toma antes que cualquier otro candado.
create function private.post_person_lock(p_guard uuid) returns void
language plpgsql security definer set search_path to ''
as $$
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('post-person:' || p_guard::text, 0));
end $$;

-- Para recibir, entregar o cambiar: la persona y, de una vez, el puesto que toca y el que deja. Así dos que se cruzan no chocan.
create function private.post_move_lock(p_guard uuid, p_posts uuid[]) returns void
language plpgsql security definer set search_path to ''
as $$
begin
  perform private.post_person_lock(p_guard);
  perform private.posts_lock(p_posts || array(
    select st.post_id from public.post_stays st where st.guard_id = p_guard and st.ended_at is null and st.reception_id is not null));
end $$;

-- Con cada hecho se vuelve a preguntar por todo lo abierto de esa persona y, si el hecho es una recepción o una llegada, se anota la suya.
create function private.post_stay_write() returns trigger
language plpgsql security definer set search_path to ''
as $$
declare
  v_row jsonb := to_jsonb(new);
  v_guard uuid;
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
  return null;
end $$;

-- Quien llegó a cubrir, no recibió y se fue callado: ningún hecho lo dice, solo la hora. El reloj de cada minuto le vuelve a preguntar a
-- la dueña por esas, sin esperar a nadie: la que otro esté tocando queda para la vuelta siguiente.
create function private.post_stay_expire(p_at timestamptz) returns void
language sql security definer set search_path to ''
as $$
  select private.post_stay_close(x.id, p_at) from (
    select s.id from public.post_stays s
     where s.ended_at is null and s.cover_event is not null
       and exists (select 1 from private.post_stay_over(s.post_id, s.reception_id, s.cover_event, p_at))
       for update of s skip locked) x
$$;

-- Quién está ahora, según los hechos: lo que se carga al publicar. Lo ya terminado no se carga: el puesto de una cobertura vieja solo se sabe
-- por lo que su turno dice hoy. Sigue en las actas.
create function private.post_stay_load(p_at timestamptz) returns void
language sql security definer set search_path to ''
as $$
  select private.post_stay_open(h.id, null) from public.post_handovers h
   where h.kind = 'reception' and h.actor_id is not null
     and not exists (select 1 from private.post_stay_over(h.post_id, h.id, null, p_at));
  select private.post_stay_open(null, a.ref_id)
    from public.shift_events a join public.shift_events c on c.id = a.ref_id
   where a.event = 'cover_arrived'
     and not exists (select 1 from private.post_stay_over(private.shift_post(c.shift_id), null, c.id, p_at))
$$;

revoke all on function
  private.post_stay_over(uuid, uuid, uuid, timestamptz), private.post_stay_close(uuid, timestamptz), private.post_stay_open(uuid, uuid),
  private.post_person_lock(uuid), private.post_move_lock(uuid, uuid[]), private.post_stay_write(),
  private.post_stay_expire(timestamptz), private.post_stay_load(timestamptz)
  from public, anon, authenticated, service_role;
