-- La ubicación real del guarda, con su margen de error.
-- Diseño: docs/disenos/ubicacion-real-del-guarda.md
-- Trae el dato y quién lo lee. No toca alertas, latido, pánico, rondas ni turnos, y el módulo nace apagado para todas las empresas.

-- Con gente adentro: cada tabla nueva apunta a personas, empresas, sitios, puestos, relevos y rondas, y eso les pide un candado. Se toman todas
-- solo si están libres; si no, se sueltan, se dejan 3 segundos para que entre lo que estaba esperando y se vuelve a intentar, hasta 10 veces.
do $$
begin
  for i in 1..10 loop
    begin
      lock table public.companies, public.profiles, public.sites, public.site_posts, public.post_handovers, public.patrol_rounds
        in share row exclusive mode nowait;
      return;
    exception when lock_not_available then
      raise notice 'Las tablas de turnos o rondas están ocupadas: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'Las tablas de turnos o rondas siguieron ocupadas después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

insert into public.modules (key, name, description, always_on, sort_order) values
  ('ubicacion', 'Ubicación y recorridos', 'Guarda por dónde camina el guarda durante su turno: última ubicación con su margen de error y el camino de cada ronda.', false, 55);

-- ---------------------------------------------------------------------------------------------------------------------------------
-- Tablas. En private a propósito: ninguna sesión las puede leer directo.
-- ---------------------------------------------------------------------------------------------------------------------------------
create table private.guard_track (
  id uuid primary key,
  guard_id uuid not null references public.profiles(id) on delete cascade,
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  reception_id uuid not null references public.post_handovers(id) on delete cascade,
  round_id uuid references public.patrol_rounds(id) on delete set null,
  phone_key uuid,
  happened_at timestamptz not null,
  received_at timestamptz not null default now(),
  lat double precision check (lat between -90 and 90),
  lng double precision check (lng between -180 and 180),
  accuracy_m real check (accuracy_m >= 0),
  is_mocked boolean not null default false,
  net text not null check (net in ('con', 'sin', 'apagado', 'no_llega')),
  net_bars smallint check (net_bars between 0 and 5),
  carrier text check (length(carrier) between 1 and 40),
  constraint guard_track_lugar check ((lat is null) = (lng is null) and (lat is null) = (accuracy_m is null))
);
comment on table private.guard_track is 'Dónde estuvo cada guarda durante su turno. Sin lat es una lectura en que el GPS no dio ubicación. Se borra a los 90 días (private.track_cleanup_tick).';
create index guard_track_recibo_idx on private.guard_track (reception_id, happened_at desc);
create index guard_track_ronda_idx on private.guard_track (round_id, happened_at) where round_id is not null;
create index guard_track_zona_idx on private.guard_track (site_id, lat, happened_at) where lat is not null;
create index guard_track_sin_gps_idx on private.guard_track (site_id, happened_at) where lat is null;
create index guard_track_edad_idx on private.guard_track (happened_at);

create table private.site_track_month (
  site_id uuid not null references public.sites(id) on delete cascade,
  month date not null,
  cell_y integer not null,
  cell_x integer not null,
  reads integer not null,
  bad_gps integer not null,
  no_net integer not null,
  rounds integer not null,
  primary key (site_id, month, cell_y, cell_x)
);
comment on table private.site_track_month is 'Resumen por cuadros de 10 m, contados desde el ecuador y el meridiano cero. Sin guarda.';

create table private.guard_track_notice (
  guard_id uuid not null references public.profiles(id) on delete cascade,
  version smallint not null,
  asked_at timestamptz not null default now(),
  accepted_at timestamptz,
  primary key (guard_id, version)
);
comment on table private.guard_track_notice is 'Qué guarda aceptó qué versión del aviso de ubicación. Con accepted_at vacío su teléfono ya preguntó y él no ha tocado "Entendido".';

alter table private.guard_track enable row level security;
alter table private.site_track_month enable row level security;
alter table private.guard_track_notice enable row level security;
revoke all on private.guard_track, private.site_track_month, private.guard_track_notice from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------------------------
-- Los límites, todos aquí. Ninguna otra función ni el teléfono los escribe.
-- ---------------------------------------------------------------------------------------------------------------------------------
create function private.track_limits(
  out notice_version integer,  -- versión del aviso al guarda; al subirla, todos lo ven otra vez
  out read_s integer,          -- cada cuánto lee mientras sigue
  out send_s integer,          -- cada cuánto manda mientras sigue
  out still_s integer,         -- cuánto sin alejarse para decir que está quieto
  out no_sensor_s integer,     -- cada cuánto lee quieto un teléfono sin sensor de movimiento
  out retry_s integer,         -- cada cuánto se vuelve a mandar lo que contestó "todavía no"
  out battery_min integer,     -- con esta carga o menos, y sin cargar, no sigue
  out queue_max integer,       -- lecturas que guarda el teléfono
  out batch_max integer,       -- lecturas por envío
  out outside_s integer,       -- cuánto se sigue al que salió
  out outside_acc_m real,      -- con más margen que este, una lectura no dice que salió
  out weak_m real,             -- con más margen que este, la lectura es floja
  out max_age_s integer,       -- más vieja que esto, no se guarda
  out late_s integer,          -- llegó tarde
  out lag_s integer,           -- lo que puede tardar en llegar una lectura detrás de su latido
  out gap_s integer,           -- hueco en la línea de la ronda
  out before_s integer,        -- cuánto atrás se muestra en la ficha
  out heading_s integer,       -- cuánto atrás se busca la pareja de la flecha
  out ahead_m real,            -- hasta dónde se busca un nombre delante
  out ahead_deg real,          -- y cuánto se puede apartar de la flecha
  out zone_days integer,
  out zone_m real,
  out zone_reads integer,
  out zone_min_days integer,
  out zone_some_pct real,      -- desde aquí, "a veces falla"
  out zone_often_pct real,     -- con más de esto, "falla seguido"
  out lost_fix_s integer,      -- una lectura sin ubicación cuenta donde estaba hasta este rato antes
  out keep_days integer,       -- decisión de Isaac, 2026-12-25
  out case_late_s integer,     -- un caso del turno puede nacer al cerrarlo
  out cut_days integer,        -- hasta cuándo se revisa si un relevo se supo tarde
  out cell_m real)
language sql immutable set search_path to '' as $$
  select 1, 20, 60, 120, 60, 900, 20, 3000, 100, 1800, 100::real, 40::real, 86400, 300, 120, 90, 1800, 300, 150::real, 30::real,
         30, 25::real, 20, 3, 5::real, 20::real, 120, 90, 3600, 3, 10::real
$$;

-- Dentro, fuera o no se sabe, contando el margen. No es private.fix_inside, que contesta si una lectura puede abrir o cerrar una alerta.
create function private.track_side(p_dist real, p_radius integer, p_accuracy real, p_mocked boolean) returns text
language sql immutable set search_path to '' as $$
  select case when p_dist is null or p_radius is null or p_accuracy is null or coalesce(p_mocked, false) then 'no_se_sabe'
              when p_dist + p_accuracy <= p_radius then 'dentro'
              when p_dist - p_accuracy > p_radius then 'fuera'
              else 'no_se_sabe' end
$$;

-- Qué puesto recibido tenía el guarda a esa hora, y desde y hasta cuándo. Con p_reception, el tramo de ese recibo.
-- Manda la hora del toque, no la de cuando llegó a la base. No es private.guard_turn_site, que suma 30 minutos antes y después del horario.
create function private.track_turn(p_guard uuid, p_at timestamptz, p_reception uuid default null)
returns table(reception_id uuid, guard_id uuid, company_id uuid, site_id uuid, post_id uuid, since timestamptz, until timestamptz, shift_end timestamptz)
language sql stable security definer set search_path to '' rows 1 as $$
  select h.id, h.actor_id, h.company_id, h.site_id, h.post_id, h.touch, f.until, s.ends_at
    from (select x.*, coalesce(x.happened_at, x.created_at) as touch
            from public.post_handovers x
           where x.kind in ('reception', 'delivery')
             and case when p_reception is not null then x.id = p_reception
                      else x.actor_id = p_guard and coalesce(x.happened_at, x.created_at) <= p_at end
           order by touch desc, x.created_at desc, x.id desc limit 1) h
    cross join lateral (
      select least(
        (select min(coalesce(n.happened_at, n.created_at)) from public.post_handovers n
          where n.actor_id = h.actor_id and n.kind in ('reception', 'delivery')
            and (coalesce(n.happened_at, n.created_at), n.created_at, n.id) > (h.touch, h.created_at, h.id)),
        -- Quien quedó sin puesto porque otro lo recibió: hasta el toque del otro, salvo que ese toque sea anterior al suyo.
        (select case when e.reason = 'displaced' and coalesce(o.happened_at, o.created_at) >= h.touch then coalesce(o.happened_at, o.created_at)
                     else e.ended_at end
           from public.post_holder_ends e left join public.post_handovers o on o.id = e.by_handover_id
          where e.reception_id = h.id)) as until) f
    -- Su horario: el turno suyo o el que cubre en ese sitio, que ya empezó a esa hora y termina después de que recibió. El que empezó de último.
    left join lateral (
      select sh.ends_at from public.shifts sh
       where sh.site_id = h.site_id and not sh.cancelled and sh.starts_at <= p_at and sh.ends_at > h.touch
         and (sh.guard_id = h.actor_id
              or exists (select 1 from public.shift_events e where e.shift_id = sh.id and e.event = 'covered' and e.covered_by = h.actor_id))
       order by sh.starts_at desc limit 1) s on true
   where h.kind = 'reception' and (p_reception is not null or f.until is null or p_at < f.until)
$$;

-- ¿Ese teléfono era el del turno a esa hora? 'si', 'no' o 'espera'. Lo dicen los latidos guardados de ese mismo turno: la base solo guarda los
-- del teléfono que lo lleva. No abre ninguna alerta: de eso avisa el latido.
create function private.track_phone_ok(p_guard uuid, p_reception uuid, p_phone uuid, p_at timestamptz) returns text
language sql stable security definer set search_path to '' as $$
  with t as (select * from private.track_turn(p_guard, p_at, p_reception)),
  b as (
    select b.phone_key from t join public.guard_beats b on b.guard_id = p_guard and b.site_id = t.site_id
       and b.happened_at >= t.since and (t.until is null or b.happened_at < t.until) and b.phone_key is not null
     order by (b.happened_at <= p_at) desc, case when b.happened_at <= p_at then b.happened_at end desc, b.happened_at limit 1),
  -- El turno entero pasó sin internet y no hay latidos: vale el teléfono que ya tiene lecturas de ese recibo, o este si es el primero.
  g as (select g.phone_key from private.guard_track g where g.reception_id = p_reception limit 1)
  select case when p_phone is null then 'no'
              when exists (select 1 from b) then case when (select b.phone_key from b) = p_phone then 'si' else 'no' end
              when (select t.until from t) is null then 'espera'
              when exists (select 1 from g) then case when (select g.phone_key from g) = p_phone then 'si' else 'no' end
              else 'si' end
$$;

-- De qué ronda es una lectura. La ronda es del puesto; si el sitio lleva una para todos, de quien recibió puesto de último a esa hora.
create function private.track_round(p_reception uuid, p_at timestamptz) returns uuid
language sql stable security definer set search_path to '' as $$
  select r.id
    from public.post_handovers h
    join public.patrol_rounds r on r.site_id = h.site_id and r.status <> 'cancelled' and r.due_at <= p_at
     and p_at <= coalesce(r.done_at, r.closed_at, 'infinity')
   where h.id = p_reception
     and (r.post_id = h.post_id
          or (r.post_id is null and h.id = (
                select x.id from public.post_handovers x
                 where x.site_id = h.site_id and x.kind = 'reception' and coalesce(x.happened_at, x.created_at) <= p_at
                   and exists (select 1 from private.track_turn(x.actor_id, p_at) t where t.reception_id = x.id)
                 order by coalesce(x.happened_at, x.created_at) desc, x.created_at desc, x.id desc limit 1)))
   order by r.due_at desc limit 1
$$;

-- Qué hace el teléfono y hasta cuándo. Sin orden de seguir, solo la posición del latido.
create function private.track_mode(p_guard uuid) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare
  l record;
  t record;
  v_last record;
  v_until timestamptz;
  v_why text := 'latido';
  v_since timestamptz;
  v_limits jsonb;
begin
  select * into l from private.track_limits();
  select * into t from private.track_turn(p_guard, now());
  -- Los números van siempre: el teléfono no tiene ninguno escrito, y con el puesto recibido sin internet puede no llegar otra orden.
  v_limits := jsonb_build_object('leer_s', l.read_s, 'mandar_s', l.send_s, 'quieto_s', l.still_s, 'sin_sensor_s', l.no_sensor_s,
    'reintento_s', l.retry_s, 'bateria_min', l.battery_min, 'cola_max', l.queue_max, 'envio_max', l.batch_max, 'vive_s', l.max_age_s);
  if t.reception_id is null then return v_limits || jsonb_build_object('modo', 'no', 'motivo', 'sin_turno'); end if;
  if not private.module_on(t.company_id, 'ubicacion') then return v_limits || jsonb_build_object('modo', 'apagado'); end if;

  -- La última lectura que dice dónde está: ni falsa, ni con un margen con el que no se puede hablar de una salida, ni en la orilla.
  select g.happened_at, private.track_side(private.photo_distance(g.lat, g.lng, x.lat, x.lng), x.radius_m, g.accuracy_m, g.is_mocked) as side
    into v_last
    from private.guard_track g join public.sites x on x.id = g.site_id
   where g.reception_id = t.reception_id and g.lat is not null and g.accuracy_m <= l.outside_acc_m
     and private.track_side(private.photo_distance(g.lat, g.lng, x.lat, x.lng), x.radius_m, g.accuracy_m, g.is_mocked) <> 'no_se_sabe'
   order by g.happened_at desc limit 1;

  -- Terminado su horario, lo de fuera se descartaría: no se sigue.
  if v_last.side = 'fuera' and t.shift_end <= now() then
    v_until := null;
  else
    select r.expires_at into v_until from public.patrol_rounds r
     where r.id = private.track_round(t.reception_id, now()) and r.status = 'pending' and r.expires_at > now();
    if v_until is not null then
      v_why := 'ronda';
      if v_last.side = 'fuera' then v_until := least(v_until, t.shift_end); end if;
    end if;
    if v_last.side = 'fuera' then
      select min(g.happened_at) into v_since
        from private.guard_track g join public.sites x on x.id = g.site_id
       where g.reception_id = t.reception_id and g.lat is not null and g.accuracy_m <= l.outside_acc_m
         and private.track_side(private.photo_distance(g.lat, g.lng, x.lat, x.lng), x.radius_m, g.accuracy_m, g.is_mocked) = 'fuera'
         and g.happened_at > coalesce((
           select max(d.happened_at) from private.guard_track d
            where d.reception_id = t.reception_id and d.lat is not null and d.accuracy_m <= l.outside_acc_m
              and private.track_side(private.photo_distance(d.lat, d.lng, x.lat, x.lng), x.radius_m, d.accuracy_m, d.is_mocked) = 'dentro'), '-infinity');
      v_since := least(v_since + make_interval(secs => l.outside_s), t.shift_end);
      if v_since > now() and (v_until is null or v_since > v_until) then
        v_until := v_since;
        v_why := 'fuera';
      end if;
    end if;
  end if;
  return jsonb_build_object('modo', case when v_until is null then 'latido' else 'seguir' end, 'motivo', v_why, 'hasta', v_until,
    'por_s', ceil(extract(epoch from v_until - now()))::int) || v_limits;
end $$;

-- Qué se contesta de cada lectura y qué se guarda. 'todavia_no' no deja nada en la base: el teléfono la vuelve a mandar.
create function private.track_store(p_guard uuid, p_phone uuid, p_reads jsonb, p_sent timestamptz) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare
  l record;
  v_all jsonb := '{}'::jsonb;
  v_one jsonb;
  v_answer text;
  r record;
  e record;
  t record;
  s record;
  v_old uuid;
  v_phone text;
begin
  select * into l from private.track_limits();
  -- Dos envíos del mismo guarda a la vez se atienden uno detrás del otro. Hoy ya los ordena la fila de su aviso, en guard_track_send; esto no
  -- depende de cómo se escriba el aviso.
  perform pg_advisory_xact_lock(hashtextextended('guard_track:' || p_guard::text, 0));
  for v_one in select x from jsonb_array_elements(p_reads) x order by x ->> 'at' loop
    v_answer := 'descartada';
    begin
      select * into r from jsonb_to_record(v_one) as y(id uuid, at timestamptz, age_s double precision, good_at timestamptz,
        lat double precision, lng double precision, acc real, mocked boolean, net text, bars smallint, carrier text);
      select g.guard_id into v_old from private.guard_track g where g.id = r.id;
      if v_old = p_guard then
        v_answer := 'guardada';
      elsif v_old is null and r.id is not null and r.at is not null then
        select x.* into e from private.entry_at(r.at, jsonb_strip_nulls(jsonb_build_object('age_s', r.age_s, 'good_at', r.good_at, 'sent', p_sent))) x;
        -- private.entry_at contesta siempre alguna hora. Dos de sus respuestas aquí harían daño: "ahora" cuando no la pudo comprobar, y el tope
        -- de las 24 horas, donde quedaría amontonado todo lo viejo.
        if e.sure and e.at > now() - make_interval(secs => l.max_age_s) then
          select * into t from private.track_turn(p_guard, e.at);
          if not found then
            v_answer := 'todavia_no';
          elsif private.module_on(t.company_id, 'ubicacion') then
            v_phone := private.track_phone_ok(p_guard, t.reception_id, p_phone, e.at);
            select x.lat, x.lng, x.radius_m into s from public.sites x where x.id = t.site_id;
            if v_phone = 'espera' then
              v_answer := 'todavia_no';
            -- Terminado su horario, solo lo de dentro del sitio: puede estar esperando al relevo.
            elsif v_phone = 'si' and (t.shift_end is null or e.at < t.shift_end
                or private.track_side(private.photo_distance(r.lat, r.lng, s.lat, s.lng), s.radius_m, r.acc, r.mocked) = 'dentro') then
              insert into private.guard_track (id, guard_id, company_id, site_id, reception_id, round_id, phone_key, happened_at,
                                               lat, lng, accuracy_m, is_mocked, net, net_bars, carrier)
              values (r.id, p_guard, t.company_id, t.site_id, t.reception_id, private.track_round(t.reception_id, e.at), p_phone, e.at,
                      r.lat, r.lng, r.acc, coalesce(r.mocked, false), r.net, r.bars, substring(btrim(r.carrier) from '^.{1,40}'));
              v_answer := 'guardada';
            end if;
          end if;
        end if;
      end if;
    exception when data_exception or integrity_constraint_violation then
      v_answer := 'descartada';  -- datos imposibles: se contesta, para que el teléfono la borre y no frene a las demás
    end;
    if v_one ->> 'id' is not null then v_all := v_all || jsonb_build_object(v_one ->> 'id', v_answer); end if;
  end loop;
  return v_all;
end $$;

-- La única puerta de entrada. La llave es la del latido.
create function public.guard_track_send(p_ticket text, p_notice integer default 0, p_reads jsonb default '[]'::jsonb, p_sent timestamptz default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  l record;
  k private.panic_tickets%rowtype;
  v_role text;
  v_company uuid;
  v_order jsonb;
  v_answers jsonb;
begin
  select * into l from private.track_limits();
  if coalesce(p_ticket, '') <> '' then
    select * into k from private.panic_tickets
     where token_hash = encode(extensions.digest(p_ticket, 'sha256'), 'hex') and issued_at > now() - interval '30 days';
    select p.role::text, p.company_id into v_role, v_company from public.profiles p join public.companies c on c.id = p.company_id and c.active
     where p.id = k.guard_id and p.active;
  end if;
  if v_role is null or v_role not in ('guard', 'supervisor', 'company_admin') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if jsonb_typeof(p_reads) is distinct from 'array' or jsonb_array_length(p_reads) > l.batch_max then
    raise exception 'Demasiadas lecturas en un envío.' using errcode = '22023';
  end if;
  -- A quien cubre sin ser guarda no se le sigue.
  if v_role <> 'guard' then return jsonb_build_object('orden', jsonb_build_object('modo', 'no', 'motivo', 'rol', 'reintento_s', l.retry_s), 'lecturas', '{}'::jsonb); end if;
  if not private.module_on(v_company, 'ubicacion') then
    return jsonb_build_object('orden', jsonb_build_object('modo', 'apagado', 'reintento_s', l.retry_s), 'lecturas',
      (select coalesce(jsonb_object_agg(x ->> 'id', 'descartada'), '{}'::jsonb) from jsonb_array_elements(p_reads) x where x ->> 'id' is not null));
  end if;
  insert into private.guard_track_notice as n (guard_id, version, accepted_at)
  values (k.guard_id, l.notice_version, case when p_notice >= l.notice_version then now() end)
  on conflict (guard_id, version) do update set accepted_at = excluded.accepted_at where n.accepted_at is null and excluded.accepted_at is not null;
  if not exists (select 1 from private.guard_track_notice n where n.guard_id = k.guard_id and n.version = l.notice_version and n.accepted_at is not null) then
    return jsonb_build_object('orden', jsonb_build_object('modo', 'aviso'), 'aviso', l.notice_version, 'lecturas',
      (select coalesce(jsonb_object_agg(x ->> 'id', 'descartada'), '{}'::jsonb) from jsonb_array_elements(p_reads) x where x ->> 'id' is not null));
  end if;
  v_answers := private.track_store(k.guard_id, k.phone_key, p_reads, p_sent);
  v_order := private.track_mode(k.guard_id);
  return jsonb_build_object('orden', v_order, 'aviso', l.notice_version, 'lecturas', v_answers);
end $$;

-- ---------------------------------------------------------------------------------------------------------------------------------
-- Lo que se lee
-- ---------------------------------------------------------------------------------------------------------------------------------
-- Hacia dónde iba. Sin una pareja de lecturas separadas por más que sus dos márgenes, no contesta: nunca se inventa.
create function private.track_heading(p_reception uuid, out degrees real, out toward text)
language sql stable security definer set search_path to '' as $$
  with l as (select * from private.track_limits()),
  t as (select * from private.track_turn(null, now(), p_reception)),
  g as (
    select g.* from t join private.guard_track g on g.reception_id = t.reception_id and (t.until is null or g.happened_at < t.until), l
     where g.lat is not null and not g.is_mocked and g.accuracy_m <= l.weak_m),
  z as (select * from g order by happened_at desc limit 1),
  a as (
    select g.* from g, z, l
     where g.happened_at < z.happened_at and g.happened_at >= z.happened_at - make_interval(secs => l.heading_s)
       and private.photo_distance(g.lat, g.lng, z.lat, z.lng) > g.accuracy_m + z.accuracy_m
     order by g.happened_at desc limit 1),
  -- Un punto de ronda o una entrada del sitio, y qué tan lejos y hacia dónde queda.
  p as (
    select x.name, private.photo_distance(z.lat, z.lng, x.lat, x.lng) as m, x.lat, x.lng
      from z cross join lateral (
        select pp.name, s.lat, s.lng from public.patrol_points pp cross join lateral private.patrol_point_spot(pp) s
         where pp.site_id = z.site_id and pp.active and s.lat is not null
        union all
        select k.name, k.lat, k.lng from public.site_marks k where k.site_id = z.site_id and k.active and k.kind <> 'camara') x),
  d as (
    select 'yo' as que, null::text as name, null::real as m, degrees(atan2(sin(radians(z.lng - a.lng)) * cos(radians(z.lat)),
             cos(radians(a.lat)) * sin(radians(z.lat)) - sin(radians(a.lat)) * cos(radians(z.lat)) * cos(radians(z.lng - a.lng)))) as g
      from z, a
    union all
    select 'punto', p.name, p.m, degrees(atan2(sin(radians(p.lng - z.lng)) * cos(radians(p.lat)),
             cos(radians(z.lat)) * sin(radians(p.lat)) - sin(radians(z.lat)) * cos(radians(p.lat)) * cos(radians(p.lng - z.lng))))
      from z, p, l where p.m <= l.ahead_m),
  y as (select case when d.g < 0 then d.g + 360 else d.g end as g from d where d.que = 'yo')
  select y.g::real,
         coalesce((select 'hacia ' || d.name from d, l
                    where d.que = 'punto' and 180 - abs(180 - abs(case when d.g < 0 then d.g + 360 else d.g end - y.g)) <= l.ahead_deg
                    order by d.m limit 1),
                  'hacia el ' || (array['norte', 'noreste', 'este', 'sureste', 'sur', 'suroeste', 'oeste', 'noroeste'])[floor((y.g + 22.5) / 45)::int % 8 + 1])
    from y
$$;

-- Si en ese lugar falla el GPS o el internet: 'casi_nunca', 'a_veces', 'seguido' o 'sin_datos'.
create function private.zone_quality(p_site uuid, p_lat double precision, p_lng double precision, p_carrier text, out gps text, out net text)
language sql stable security definer set search_path to '' as $$
  with l as (select * from private.track_limits()),
  g as (
    select g.* from l, private.guard_track g
     where g.site_id = p_site and g.lat between p_lat - l.zone_m / 110000 and p_lat + l.zone_m / 110000 and not g.is_mocked
       and g.happened_at > now() - make_interval(days => l.zone_days) and private.photo_distance(g.lat, g.lng, p_lat, p_lng) <= l.zone_m
    union all
    -- La que no dio ubicación cuenta donde estaba la última buena del mismo guarda.
    select n.* from l, private.guard_track n cross join lateral (
        select b.lat, b.lng from private.guard_track b
         where b.reception_id = n.reception_id and b.lat is not null and not b.is_mocked and b.happened_at <= n.happened_at
           and b.happened_at >= n.happened_at - make_interval(secs => l.lost_fix_s)
         order by b.happened_at desc limit 1) u
     where n.site_id = p_site and n.lat is null and n.happened_at > now() - make_interval(days => l.zone_days)
       and private.photo_distance(u.lat, u.lng, p_lat, p_lng) <= l.zone_m),
  -- Lo que se leyó después de dejar el puesto, cuando el relevo se supo tarde, no cuenta mientras se borra.
  c as (select x.reception_id, t.until from (select distinct reception_id from g) x cross join lateral private.track_turn(null, now(), x.reception_id) t),
  v as (select g.*, (g.happened_at at time zone private.photo_tz())::date as d from g join c using (reception_id) where c.until is null or g.happened_at < c.until),
  n as (
    select 'gps' as que, count(*) as n, count(distinct d) as dias, count(*) filter (where v.lat is null or v.accuracy_m > l.weak_m) as malas from v, l
    union all
    select 'net', count(*), count(distinct d), count(*) filter (where v.net in ('sin', 'no_llega')) from v
     where v.net <> 'apagado' and v.carrier = p_carrier),
  q as (
    select n.que, case when n.n < l.zone_reads or n.dias < l.zone_min_days then 'sin_datos'
                       when 100.0 * n.malas / n.n < l.zone_some_pct then 'casi_nunca'
                       when 100.0 * n.malas / n.n <= l.zone_often_pct then 'a_veces'
                       else 'seguido' end as r from n, l)
  select (select r from q where que = 'gps'), (select r from q where que = 'net')
$$;

-- La frase que ayuda a decidir. Gana el primer renglón que se cumpla; los números son los de la tabla del diseño. No cambia ninguna alerta.
create function private.place_advice(
  p_company uuid,
  p_over timestamptz,   -- fin de su horario, si terminó, no entregó y su última señal es más nueva que su última lectura
  p_silent boolean,     -- dejó de reportar
  p_last text,          -- la última lectura: 'falsa', 'sin' (no dio ubicación), 'dentro', 'fuera' o 'no_se_sabe'
  p_weak boolean,       -- la última lectura es floja
  p_before text,        -- la anterior con ubicación y que no es falsa: 'dentro', 'fuera', 'no_se_sabe' o null
  p_before_at timestamptz,
  p_gps text,           -- cómo falla el GPS ahí (private.zone_quality)
  p_net_zone text,      -- cómo falla el internet ahí
  p_net text) returns text
language sql stable set search_path to '' as $$
  select case
    when p_over is not null then 'Su turno terminó a las ' || private.hora(p_company, p_over)
      || ' y no ha entregado el puesto. Si salió del sitio, ya no se guarda dónde está. Llámelo.'  -- 0
    when p_last = 'falsa' then 'El teléfono manda una ubicación falsa. Llámelo.'  -- 1
    when p_silent and p_net_zone = 'casi_nunca' then 'Aquí el internet casi nunca falla y dejó de reportar. Llámelo ya.'  -- 2
    when p_silent and p_net_zone in ('a_veces', 'seguido') then 'Dejó de reportar, y aquí el internet '
      || case p_net_zone when 'seguido' then 'falla seguido' else 'a veces falla' end || '. Confírmelo con una llamada.'  -- 3
    when p_silent then 'Dejó de reportar, y de esta zona faltan datos de internet. Confírmelo con una llamada.'  -- 4
    when p_last = 'sin' and p_before is null then 'El GPS no ha dado una ubicación confiable en este turno. Llámelo.'  -- 5
    when p_last = 'sin' and p_before = 'dentro' then 'Ahora el GPS no da su ubicación. A las ' || private.hora(p_company, p_before_at)
      || ' estaba dentro del sitio.'  -- 6
    when p_last = 'sin' then 'Ahora el GPS no da su ubicación. A las ' || private.hora(p_company, p_before_at) || ' estaba '
      || case p_before when 'fuera' then 'fuera' else 'en la orilla' end || ' del sitio. Confírmelo con una llamada.'  -- 7
    when p_last = 'dentro' then 'Está dentro del sitio, contando el margen de error.'  -- 8
    when p_last = 'no_se_sabe' then 'El margen de error cruza la orilla del sitio: puede estar dentro o fuera. Confírmelo con una llamada.'  -- 9
    when p_gps in ('a_veces', 'seguido') then 'Aquí el GPS ' || case p_gps when 'seguido' then 'falla seguido' else 'a veces falla' end
      || '. Confírmelo con una llamada.'  -- 10
    when p_gps is distinct from 'casi_nunca' then 'Faltan datos del GPS en esta zona. Confírmelo con una llamada.'  -- 11
    when p_weak then 'Esta lectura es floja, aunque aquí el GPS casi nunca falla. Espere la siguiente o llámelo.'  -- 12
    when p_net = 'con' and p_net_zone = 'casi_nunca' then 'GPS bueno y señal buena, y aquí casi nunca fallan. Es probable que sí esté fuera.'  -- 13
    else 'GPS bueno, y aquí casi nunca falla. Es probable que sí esté fuera.'  -- 14
  end
$$;

-- La última ubicación de un guarda de turno en ese sitio, y lo que ayuda a leerla; o por qué no hay ninguna.
create function public.guard_place(p_guard uuid, p_site uuid) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare
  l record;
  t record;
  s record;
  u private.guard_track%rowtype;   -- la última
  b private.guard_track%rowtype;   -- la última con ubicación y que no es falsa
  h record;
  z record;
  n record;
  v_company uuid;
  v_beat timestamptz;
  v_over timestamptz;
  v_silent boolean;
  v_last text;
  v_before text;
begin
  if not private.can_see_rounds(p_site) then raise exception 'no autorizado' using errcode = '42501'; end if;
  select x.company_id, x.lat, x.lng, x.radius_m into s from public.sites x where x.id = p_site;
  if not private.module_on(s.company_id, 'ubicacion') then return jsonb_build_object('estado', 'apagado'); end if;
  select * into l from private.track_limits();
  select * into t from private.track_turn(p_guard, now());
  if not found then
    -- Está cubriendo este sitio sin haber recibido el puesto, o no está aquí.
    return jsonb_build_object('estado', case when exists (
      select 1 from public.shift_events e join public.shifts sh on sh.id = e.shift_id and sh.site_id = p_site and not sh.cancelled and sh.ends_at > now()
       where e.event = 'covered' and e.covered_by = p_guard and private.cover_open(e.id)) then 'cubre' else 'fuera_de_turno' end);
  end if;
  if t.site_id <> p_site then return jsonb_build_object('estado', 'fuera_de_turno'); end if;

  select * into u from private.guard_track g where g.reception_id = t.reception_id and (t.until is null or g.happened_at < t.until)
   order by g.happened_at desc, g.received_at desc limit 1;
  select * into b from private.guard_track g
   where g.reception_id = t.reception_id and (t.until is null or g.happened_at < t.until) and g.lat is not null and not g.is_mocked
   order by g.happened_at desc, g.received_at desc limit 1;
  select p.last_beat_at into v_beat from public.guard_presence p where p.guard_id = p_guard and p.site_id = p_site and p.last_beat_at >= t.since;
  if t.shift_end <= now() and v_beat > coalesce(u.happened_at, '-infinity') + make_interval(secs => l.lag_s) then v_over := t.shift_end; end if;

  if u.id is null then
    select x.accepted_at into n from private.guard_track_notice x where x.guard_id = p_guard and x.version = l.notice_version;
    return jsonb_strip_nulls(jsonb_build_object(
      'estado', case when not found then 'sin_version' when n.accepted_at is null then 'sin_aviso' else 'sin_lecturas' end,
      'frase', case when v_over is not null then private.place_advice(s.company_id, v_over, false, null, false, null, null, null, null, null) end));
  end if;

  v_silent := now() - greatest(v_beat, u.received_at, t.since) >= (select make_interval(secs => r.orange_s) from private.presence_rule('silent', p_site) r);
  v_before := case when b.id is not null then private.track_side(private.photo_distance(b.lat, b.lng, s.lat, s.lng), s.radius_m, b.accuracy_m, false) end;
  v_last := case when u.is_mocked then 'falsa' when u.lat is null then 'sin' else v_before end;
  select * into h from private.track_heading(t.reception_id);
  select * into z from private.zone_quality(p_site, b.lat, b.lng, coalesce(u.carrier, b.carrier));

  return jsonb_build_object(
    'estado', 'ok',
    'ultima', jsonb_build_object('a', u.happened_at, 'llego', u.received_at,
      'tarde', u.received_at - u.happened_at > make_interval(secs => l.late_s), 'falsa', u.is_mocked, 'ubico', u.lat is not null),
    'lugar', case when b.id is not null then jsonb_build_object('a', b.happened_at, 'lat', b.lat, 'lng', b.lng, 'margen', round(b.accuracy_m),
      'lado', v_before, 'floja', b.accuracy_m > l.weak_m) end,
    'antes', coalesce((
      select jsonb_agg(jsonb_build_object('a', g.happened_at, 'lat', g.lat, 'lng', g.lng, 'margen', round(g.accuracy_m)) order by g.happened_at)
        from private.guard_track g
       where g.reception_id = t.reception_id and g.lat is not null and not g.is_mocked and g.accuracy_m <= l.weak_m
         and g.happened_at < b.happened_at and g.happened_at >= b.happened_at - make_interval(secs => l.before_s)), '[]'::jsonb),
    'rumbo', round(h.degrees), 'hacia', h.toward,
    'internet', jsonb_build_object('estado', u.net, 'barras', u.net_bars, 'compania', u.carrier),
    'apagados', coalesce((
      -- Cada rato seguido con el internet apagado a mano, con sus horas. El último sigue abierto si no hay lectura después.
      select jsonb_agg(jsonb_build_object('de', y.de, 'a', y.a) order by y.de)
        from (select min(x.happened_at) as de, max(x.sigue) as a
                from (select g.happened_at, g.net, lead(g.happened_at) over w as sigue,
                             count(*) filter (where g.net <> 'apagado') over w as tramo
                        from private.guard_track g where g.reception_id = t.reception_id and (t.until is null or g.happened_at < t.until)
                      window w as (order by g.happened_at, g.id)) x
               where x.net = 'apagado' group by x.tramo) y
       where y.a is not null), '[]'::jsonb),
    'zona', jsonb_build_object('gps', z.gps, 'internet', z.net),
    'frase', private.place_advice(s.company_id, v_over, v_silent, v_last, u.accuracy_m > l.weak_m, v_before, b.happened_at, z.gps, z.net, u.net));
end $$;

-- El camino de una ronda: un tramo por persona, en orden, con cada hueco marcado.
create function public.round_path(p_round uuid) returns jsonb
language plpgsql stable security definer set search_path to '' as $$
declare
  r public.patrol_rounds%rowtype;
begin
  select * into r from public.patrol_rounds where id = p_round;
  if r.id is null or not private.can_see_rounds(r.site_id) then raise exception 'no autorizado' using errcode = '42501'; end if;
  if not private.module_on(r.company_id, 'ubicacion') then return '[]'::jsonb; end if;
  return coalesce((
    with l as (select * from private.track_limits()),
    c as (select x.reception_id, t.guard_id, t.since, t.until
            from (select distinct g.reception_id from private.guard_track g where g.round_id = p_round) x
            cross join lateral private.track_turn(null, now(), x.reception_id) t),
    g as (
      select g.*, c.since, lag(g.happened_at) over (partition by g.reception_id order by g.happened_at) as previa
        from private.guard_track g join c using (reception_id)
       where g.round_id = p_round and g.lat is not null and not g.is_mocked and (c.until is null or g.happened_at < c.until)
         and g.happened_at <= coalesce(r.done_at, r.closed_at, 'infinity')),
    k as (
      select g.reception_id, g.guard_id, g.since, min(g.happened_at) as de,
             jsonb_agg(jsonb_build_object('a', g.happened_at, 'lat', g.lat, 'lng', g.lng, 'margen', round(g.accuracy_m), 'floja', g.accuracy_m > l.weak_m,
                                          'hueco', coalesce(g.happened_at - g.previa > make_interval(secs => l.gap_s), false)) order by g.happened_at) as puntos
        from g, l group by g.reception_id, g.guard_id, g.since)
    select jsonb_agg(jsonb_build_object('guarda', k.guard_id, 'nombre', p.full_name, 'desde', k.since, 'puntos', k.puntos) order by k.de)
      from k left join public.profiles p on p.id = k.guard_id), '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------------------------------------------------------------------------
-- Lo que se borra. Es la única excepción a "el historial no se borra", y es decisión de Isaac.
-- ---------------------------------------------------------------------------------------------------------------------------------
create function private.track_cleanup_tick() returns void
language plpgsql security definer set search_path to '' as $$
begin
  if not pg_try_advisory_xact_lock(hashtextextended('track_cleanup', 0)) then return; end if;  -- la vuelta anterior sigue: esta sobra

  -- Lo leído después de dejar el puesto, cuando el relevo se supo tarde. No va al resumen: nunca debió guardarse.
  delete from private.guard_track g
   using (select x.reception_id, t.until
            from (select distinct k.reception_id from private.guard_track k, private.track_limits() l
                   where k.received_at > now() - make_interval(days => l.cut_days)) x
            cross join lateral private.track_turn(null, now(), x.reception_id) t) c
   where g.reception_id = c.reception_id and g.happened_at >= c.until;

  -- Lo que cumplió su tiempo: se suma al resumen y se borra en el mismo paso.
  with l as (select * from private.track_limits()),
  v as (
    select g.id, g.reception_id, coalesce(g.round_id, g.reception_id) as grupo,
           (coalesce(r.due_at, g.happened_at) at time zone private.photo_tz())::date as d
      from l, private.guard_track g left join public.patrol_rounds r on r.id = g.round_id
     -- Una ronda va toda con el día en que se abrió, aunque haya terminado al día siguiente: el renglón de abajo es el que decide.
     where g.happened_at < now() - make_interval(days => l.keep_days - 1)
       and (coalesce(r.due_at, g.happened_at) at time zone private.photo_tz())::date < (now() at time zone private.photo_tz())::date - l.keep_days),
  -- Con un pánico o un caso todavía abierto de ese turno, se queda; y con él toda la ronda, también lo que caminó otro.
  a as (
    select x.reception_id from (select distinct reception_id from v) x cross join lateral private.track_turn(null, now(), x.reception_id) t, l
     where exists (select 1 from public.panic_events e where e.closed_at is null and (e.site_id = t.site_id or e.sender_id = t.guard_id)
                      and e.happened_at >= t.since and e.happened_at <= coalesce(t.until, 'infinity'))
        or exists (select 1 from public.alerts e where (e.guard_id = t.guard_id or e.post_id = t.post_id)
                      and private.alert_status(e) not in ('cerrada', 'resuelta')
                      and e.created_at >= t.since and e.created_at <= coalesce(t.until + make_interval(secs => l.case_late_s), 'infinity'))),
  q as (select distinct v.grupo, v.d from v join a using (reception_id)),
  p as (
    select v.id, v.d from v
     where not exists (select 1 from q where q.grupo = v.grupo and q.d = v.d)),
  x as (delete from private.guard_track g using p where g.id = p.id returning g.*, p.d),
  y as (
    select x.*, coalesce(x.lat, u.lat) as la, coalesce(x.lng, u.lng) as lo
      from l, x left join lateral (
        select b.lat, b.lng from private.guard_track b
         where x.lat is null and b.reception_id = x.reception_id and b.lat is not null and not b.is_mocked and b.happened_at <= x.happened_at
           and b.happened_at >= x.happened_at - make_interval(secs => l.lost_fix_s)
         order by b.happened_at desc limit 1) u on true
     where not x.is_mocked),
  f as (select y.*, floor(y.la * 111320 / l.cell_m)::int as cy from y, l where y.la is not null),
  -- El ancho de un cuadro se mide en su propia fila: así la cuadrícula es la misma para todos y no depende del pin del sitio.
  c as (select f.*, floor(f.lo * 111320 * cos(radians(f.cy * l.cell_m / 111320)) / l.cell_m)::int as cx from f, l)
  insert into private.site_track_month as m (site_id, month, cell_y, cell_x, reads, bad_gps, no_net, rounds)
  select c.site_id, date_trunc('month', c.d)::date, c.cy, c.cx, count(*), count(*) filter (where c.lat is null or c.accuracy_m > (select weak_m from l)),
         count(*) filter (where c.net in ('sin', 'no_llega')), count(distinct c.round_id)
    from c group by 1, 2, 3, 4
  on conflict (site_id, month, cell_y, cell_x) do update
    set reads = m.reads + excluded.reads, bad_gps = m.bad_gps + excluded.bad_gps, no_net = m.no_net + excluded.no_net, rounds = m.rounds + excluded.rounds;
end $$;

select cron.schedule('track-cleanup', '41 * * * *', 'select private.track_cleanup_tick()');

revoke all on function private.track_limits(), private.track_side(real, integer, real, boolean), private.track_turn(uuid, timestamptz, uuid),
  private.track_phone_ok(uuid, uuid, uuid, timestamptz), private.track_round(uuid, timestamptz), private.track_mode(uuid),
  private.track_store(uuid, uuid, jsonb, timestamptz), private.track_heading(uuid),
  private.zone_quality(uuid, double precision, double precision, text),
  private.place_advice(uuid, timestamptz, boolean, text, boolean, text, timestamptz, text, text, text), private.track_cleanup_tick()
  from public, anon, authenticated;
revoke all on function public.guard_track_send(text, integer, jsonb, timestamptz), public.guard_place(uuid, uuid), public.round_path(uuid) from public, anon;
grant execute on function public.guard_track_send(text, integer, jsonb, timestamptz) to anon, authenticated;
grant execute on function public.guard_place(uuid, uuid), public.round_path(uuid) to authenticated;
