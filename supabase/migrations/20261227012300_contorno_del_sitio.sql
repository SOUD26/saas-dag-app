-- El contorno de un sitio, dibujado desde el mapa de la vista 3D. Diseño: docs/disenos/vista-contorno.md
-- Solo se guarda y se muestra: la llegada, el latido y las alertas siguen con el círculo. Por eso no va en `sites`, donde alguna función que hoy
-- lee el radio podría tomarlo antes de tiempo.

-- Con gente adentro: las tablas nuevas cuelgan de sitios, empresas y personas, que usa todo el mundo. Se espera 2 segundos por la primera y las otras
-- se toman solo si están libres. Si no se puede, se sueltan, se dejan 3 segundos para que entre lo que estaba esperando y se intenta otra vez.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  perform set_config('lock_timeout', '2s', true);
  for i in 1..10 loop
    begin
      lock table public.sites in share row exclusive mode;
      lock table public.companies, public.profiles in share row exclusive mode nowait;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then
      raise notice 'La tabla de sitios, empresas o personas está ocupada: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'La tabla de sitios, empresas o personas siguió ocupada después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

create table public.site_outlines (
  site_id uuid primary key references public.sites(id) on delete cascade,
  company_id uuid not null references public.companies(id) on delete cascade,
  active boolean not null default true,
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);
create index site_outlines_company_idx on public.site_outlines (company_id);
comment on table public.site_outlines is 'Si un sitio tiene contorno dibujado, y quién lo cambió. Solo de referencia: la llegada y las alertas usan el círculo de public.sites. Se lee por public.site_outline_view y se escribe por public.save_site_outline.';

create table public.site_outline_corners (
  site_id uuid not null references public.site_outlines(site_id) on delete cascade,
  corner integer not null constraint site_outline_corners_corner check (corner between 1 and 100),
  lat double precision not null constraint site_outline_corners_lat check (lat between -90 and 90),
  lng double precision not null constraint site_outline_corners_lng check (lng between -180 and 180),
  primary key (site_id, corner)
);
comment on table public.site_outline_corners is 'Las esquinas del contorno, en orden; la última se une con la primera. En columnas lat y lng, para que la copia de pruebas las corra junto con su sitio (ci/anonimizar.sql).';

alter table public.site_outlines enable row level security;
alter table public.site_outline_corners enable row level security;
revoke all on public.site_outlines, public.site_outline_corners from public, anon, authenticated;

-- Dueña de "¿este lugar está dentro de esta forma?". [p_corners]: [[lat, lng], …] en orden. Mide en metros desde la primera esquina, así que la
-- respuesta depende solo de la forma y del lugar. Sobre la línea, a 10 centímetros o menos de un lado, es dentro: sin esa medida lo decidirían los
-- decimales. No es el margen del GPS.
create or replace function private.outline_has(p_corners jsonb, p_lat double precision, p_lng double precision) returns boolean
language sql immutable security definer set search_path = '' as $$
  with e as (
    select t.n, (t.c ->> 0)::float8 as lat, (t.c ->> 1)::float8 as lng, 111320 * cos(radians((p_corners #>> '{0,0}')::float8)) as kx
      from jsonb_array_elements(p_corners) with ordinality t(c, n)
  ), m as (  -- cada esquina, con el lugar en el cero
    select n, (lng - p_lng) * kx as x, (lat - p_lat) * 110540 as y from e
  ), l as (
    select x, y, coalesce(lead(x) over w, first_value(x) over w) as x2, coalesce(lead(y) over w, first_value(y) over w) as y2 from m window w as (order by n)
  ), d as (
    select x, y, x2, y2, greatest(0, least(1, coalesce(-(x * (x2 - x) + y * (y2 - y)) / nullif((x2 - x) ^ 2 + (y2 - y) ^ 2, 0), 0))) as t from l
  )
  select bool_or(sqrt((x + t * (x2 - x)) ^ 2 + (y + t * (y2 - y)) ^ 2) <= 0.1)
      or count(*) filter (where case when (y > 0) <> (y2 > 0) then x - y * (x2 - x) / (y2 - y) > 0 else false end) % 2 = 1
    from d
$$;

-- Dueña de "¿esta forma sirve como contorno?". Si no, lo dice como se lee en pantalla y, en `detail`, qué número de esquina hay que mirar.
create or replace function private.outline_check(p_corners jsonb) returns void
language plpgsql immutable security definer set search_path = '' as $$
declare
  c constant float8 := 0.1;  -- metros: lo mismo que "sobre la línea" en private.outline_has
  n int;
  x float8[];
  y float8[];
  kx float8;
  v_area float8 := 0;
  v_far int := 1;
  v_max float8 := 0;
  t float8;
  j int;
  k int;
begin
  if jsonb_typeof(coalesce(p_corners, 'null')) <> 'array' then
    raise exception 'contorno inválido' using errcode = '22023';
  end if;
  n := jsonb_array_length(p_corners);
  if n < 3 then
    raise exception 'El contorno necesita al menos 3 esquinas.' using errcode = '22023';
  end if;
  if n > 100 then
    raise exception 'Ya tiene 100 esquinas, que es el máximo. Quite una para agregar otra.' using errcode = '22023';
  end if;
  for i in 0..n - 1 loop
    if jsonb_typeof(p_corners -> i) <> 'array' or jsonb_typeof(p_corners -> i -> 0) is distinct from 'number' or jsonb_typeof(p_corners -> i -> 1) is distinct from 'number'
       or jsonb_array_length(p_corners -> i) <> 2 or (p_corners -> i ->> 0)::float8 not between -90 and 90 or (p_corners -> i ->> 1)::float8 not between -180 and 180 then
      raise exception 'La esquina % no trae bien su lugar.', i + 1 using errcode = '22023', detail = (i + 1)::text;
    end if;
  end loop;
  kx := 111320 * cos(radians((p_corners #>> '{0,0}')::float8));
  for i in 1..n loop
    x[i] := ((p_corners -> (i - 1) ->> 1)::float8 - (p_corners #>> '{0,1}')::float8) * kx;
    y[i] := ((p_corners -> (i - 1) ->> 0)::float8 - (p_corners #>> '{0,0}')::float8) * 110540;
  end loop;

  for i in 2..n loop
    for q in 1..i - 1 loop
      if sqrt((x[i] - x[q]) ^ 2 + (y[i] - y[q]) ^ 2) < 1 then
        raise exception 'Hay dos esquinas en el mismo lugar. Quite una.' using errcode = '22023', detail = i::text;
      end if;
    end loop;
  end loop;

  -- Todas en la misma recta: ninguna se aparta de la que va de la primera a la más lejana.
  for i in 2..n loop
    if sqrt(x[i] ^ 2 + y[i] ^ 2) > v_max then v_max := sqrt(x[i] ^ 2 + y[i] ^ 2); v_far := i; end if;
  end loop;
  if not exists (select 1 from generate_series(2, n) i where abs(x[v_far] * y[i] - y[v_far] * x[i]) / v_max > c) then
    raise exception 'Las esquinas están en línea recta y no encierran nada. Mueva la esquina 3.' using errcode = '22023', detail = '3';
  end if;

  -- Una esquina sobre un lado que no es suyo: la línea se toca, o se devuelve sobre sí misma.
  for i in 1..n loop
    for q in 1..n loop
      j := q % n + 1;
      continue when i in (q, j);
      t := greatest(0, least(1, ((x[i] - x[q]) * (x[j] - x[q]) + (y[i] - y[q]) * (y[j] - y[q])) / ((x[j] - x[q]) ^ 2 + (y[j] - y[q]) ^ 2)));
      if sqrt((x[q] + t * (x[j] - x[q]) - x[i]) ^ 2 + (y[q] + t * (y[j] - y[q]) - y[i]) ^ 2) <= c then
        raise exception 'La esquina % cae sobre otro lado. Muévala o quítela.', i using errcode = '22023', detail = i::text;
      end if;
    end loop;
  end loop;

  -- Dos lados que se cruzan: cada uno deja las puntas del otro a lados distintos.
  for i in 1..n loop
    for q in 1..i - 1 loop
      j := i % n + 1;
      k := q + 1;
      continue when k = i or j = q;
      if ((x[j] - x[i]) * (y[q] - y[i]) - (y[j] - y[i]) * (x[q] - x[i]) > 0) <> ((x[j] - x[i]) * (y[k] - y[i]) - (y[j] - y[i]) * (x[k] - x[i]) > 0)
         and ((x[k] - x[q]) * (y[i] - y[q]) - (y[k] - y[q]) * (x[i] - x[q]) > 0) <> ((x[k] - x[q]) * (y[j] - y[q]) - (y[k] - y[q]) * (x[j] - x[q]) > 0) then
        raise exception 'La línea se cruza. Mueva la esquina marcada en rojo.' using errcode = '22023', detail = greatest(i, j)::text;
      end if;
    end loop;
  end loop;

  for i in 1..n loop
    j := i % n + 1;
    v_area := v_area + x[i] * y[j] - x[j] * y[i];
  end loop;
  if abs(v_area) / 2 < 100 then
    raise exception 'Es muy pequeño para ser un sitio. Aléjelo o agregue esquinas.' using errcode = '22023';
  end if;
end $$;
revoke all on function private.outline_has(jsonb, double precision, double precision), private.outline_check(jsonb) from public, anon, authenticated;

-- Dueña de quién ve el contorno de un sitio y de "¿cambió desde que lo leí?". Uno quitado solo le llega a quien puede volver a ponerlo.
create or replace function public.site_outline_view(p_site uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_edits boolean := private.photo_manages_site(p_site);
  v_active boolean;
  v_corners jsonb;
begin
  if not private.can_see_rounds(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select o.active, (select jsonb_agg(jsonb_build_array(c.lat, c.lng) order by c.corner) from public.site_outline_corners c where c.site_id = o.site_id)
    into v_active, v_corners
    from public.site_outlines o where o.site_id = p_site;
  return jsonb_build_object(
    'puede', v_edits,
    'marca', md5(coalesce(v_active::text || v_corners::text, '')),
    'activo', coalesce(v_active, false),
    'esquinas', case when v_active or v_edits then coalesce(v_corners, '[]') else '[]' end);
end $$;

-- Qué queda fuera de una forma que se está dibujando. Los puntos de ronda, las entradas, las cámaras y la ubicación del sitio los busca aquí, como
-- están en este momento; de los puestos contesta por los que le mandan, [{id, lat, lng}], porque su lugar vive en el modelo 3D.
create or replace function public.site_outline_outside(p_site uuid, p_corners jsonb, p_posts jsonb default '[]') returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if jsonb_typeof(coalesce(p_posts, 'null')) <> 'array' or jsonb_array_length(p_posts) > 500 then
    raise exception 'lista de puestos inválida' using errcode = '22023';
  end if;
  perform private.outline_check(p_corners);
  return coalesce((
    select jsonb_agg(jsonb_build_object('que', x.que, 'id', x.id) order by x.que, x.id)
      from (select 'sitio' as que, s.id::text as id, s.lat, s.lng from public.sites s where s.id = p_site
            union all
            select 'punto', p.id::text, l.lat, l.lng from public.patrol_points p cross join lateral private.patrol_point_spot(p) l where p.site_id = p_site and p.active
            union all
            select case m.kind when 'camara' then 'camara' else 'entrada' end, m.id::text, m.lat, m.lng from public.site_marks m where m.site_id = p_site and m.active
            union all
            select 'puesto', q ->> 'id', (q ->> 'lat')::float8, (q ->> 'lng')::float8 from jsonb_array_elements(p_posts) q) x
     where x.lat is not null and x.lng is not null and not private.outline_has(p_corners, x.lat, x.lng)), '[]');
end $$;

-- Dibuja, cambia, quita ([p_active] falso) o vuelve a poner el contorno de un sitio, todo o nada. [p_corners] nulo deja la forma como está. [p_seen]:
-- la marca que dio public.site_outline_view. Si otra persona lo cambió mientras tanto no se guarda nada y se dice; repetir un envío que ya entró
-- contesta que sí. Solo a las esquinas nuevas o movidas se les mira qué tan lejos quedan del sitio.
create or replace function public.save_site_outline(p_site uuid, p_corners jsonb, p_active boolean, p_seen text) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_before jsonb;
  v_corners jsonb;
  v_company uuid;
  v_far integer;
  v_item record;
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_active is null then
    raise exception 'falta decir si el contorno queda puesto' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('patrol-points:' || p_site::text, 0));
  v_before := public.site_outline_view(p_site);
  v_corners := coalesce(nullif(p_corners, 'null'), v_before -> 'esquinas');
  if p_active or p_corners is not null then
    perform private.outline_check(v_corners);
  end if;
  -- Lo que quedaría es lo que ya hay: nada que quitar, o un envío repetido.
  if p_active = (v_before ->> 'activo')::boolean and v_corners = v_before -> 'esquinas' then return; end if;
  if p_seen is distinct from v_before ->> 'marca' then
    raise exception 'Otra persona cambió el contorno de este sitio mientras usted editaba.' using errcode = 'RP001';
  end if;
  select s.company_id into v_company from public.sites s where s.id = p_site;
  for v_item in select c, n from jsonb_array_elements(v_corners) with ordinality t(c, n) loop
    continue when exists (select 1 from jsonb_array_elements(v_before -> 'esquinas') a(c) where a.c = v_item.c);
    v_far := private.patrol_check_place(p_site, (v_item.c ->> 0)::float8, (v_item.c ->> 1)::float8);
    if v_far is not null then
      raise exception 'Ese lugar queda a % m del sitio. Póngalo más cerca.', to_char(v_far, 'FM999,999,999') using errcode = '22023', detail = v_item.n::text;
    end if;
  end loop;
  insert into public.site_outlines (site_id, company_id, active, updated_by) values (p_site, v_company, p_active, (select auth.uid()))
  on conflict (site_id) do update set active = excluded.active, updated_by = excluded.updated_by, updated_at = now();
  if v_corners <> v_before -> 'esquinas' then
    delete from public.site_outline_corners where site_id = p_site;
    insert into public.site_outline_corners (site_id, corner, lat, lng)
    select p_site, n, (c ->> 0)::float8, (c ->> 1)::float8 from jsonb_array_elements(v_corners) with ordinality t(c, n);
  end if;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'site_outline_saved', p_site::text || ' · '
          || case when not p_active then 'contorno quitado'
                  when jsonb_array_length(v_before -> 'esquinas') = 0 then 'contorno dibujado'
                  when not (v_before ->> 'activo')::boolean then 'contorno puesto otra vez'
                  else 'contorno cambiado' end
          || ' · ' || jsonb_array_length(v_corners) || ' esquinas');
end $$;
revoke all on function public.site_outline_view(uuid), public.site_outline_outside(uuid, jsonb, jsonb), public.save_site_outline(uuid, jsonb, boolean, text) from public, anon;
grant execute on function public.site_outline_view(uuid), public.site_outline_outside(uuid, jsonb, jsonb), public.save_site_outline(uuid, jsonb, boolean, text) to authenticated;
