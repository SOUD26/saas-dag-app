-- Entradas, salidas y cámaras de un sitio, puestas y movidas desde el mapa de la vista 3D.
-- Diseño: docs/disenos/vista-entradas-y-camaras.md
-- Nadie lee ni escribe las dos tablas directo: dónde no llega ninguna cámara es el mapa de los puntos ciegos del sitio.

-- Con gente adentro: la tabla de sitios la usa todo el mundo. Se espera 2 segundos por ella y las otras se toman solo si están libres. Si no se
-- puede, se sueltan, se dejan 3 segundos para que entre lo que estaba esperando y se vuelve a intentar, hasta 10 veces.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  perform set_config('lock_timeout', '2s', true);
  for i in 1..10 loop
    begin
      lock table public.sites in access exclusive mode;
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

create table public.site_marks (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  kind text not null constraint site_marks_kind check (kind in ('entrada', 'salida', 'ambas', 'camara')),
  name text not null constraint site_marks_name check (name = btrim(name) and length(name) between 2 and 40),
  lat double precision not null constraint site_marks_lat check (lat between -90 and 90),
  lng double precision not null constraint site_marks_lng check (lng between -180 and 180),
  heading double precision not null constraint site_marks_heading check (heading >= 0 and heading < 360),
  range_m double precision,
  sort_order integer not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint site_marks_range check (case when kind = 'camara' then range_m is not null and range_m between 3 and 150 else range_m is null end)
);
create index site_marks_site_idx on public.site_marks (site_id);
create index site_marks_company_idx on public.site_marks (company_id);
comment on table public.site_marks is 'Entradas, salidas y cámaras de un sitio. Se lee por public.site_marks_view y se escribe por public.save_site_marks.';
comment on column public.site_marks.heading is 'Hacia dónde mira: grados desde el norte, a la derecha.';
comment on column public.site_marks.range_m is 'Hasta dónde alcanza a ver, en metros. Solo las cámaras.';

create table public.site_marks_sheets (
  site_id uuid primary key references public.sites(id) on delete cascade,
  company_id uuid not null references public.companies(id) on delete cascade,
  no_cameras boolean not null,
  said_by uuid references public.profiles(id) on delete set null,
  said_at timestamptz not null default now()
);
create index site_marks_sheets_company_idx on public.site_marks_sheets (company_id);
comment on table public.site_marks_sheets is 'Si alguien dijo que el sitio no tiene cámaras. Sin fila, o en falso: nadie lo ha dicho.';

alter table public.site_marks enable row level security;
alter table public.site_marks_sheets enable row level security;
revoke all on public.site_marks, public.site_marks_sheets from public, anon, authenticated;

-- Dueña de "¿cambiaron desde que alguien las leyó?".
create or replace function private.site_marks_stamp(p_site uuid) returns text
language sql stable security definer set search_path = '' as $$
  select md5(coalesce((select string_agg(jsonb_build_array(m.id, m.kind, m.name, m.lat, m.lng, m.heading, m.range_m, m.sort_order, m.active)::text, '|' order by m.id)
                         from public.site_marks m where m.site_id = p_site), '')
             || case when exists (select 1 from public.site_marks_sheets h where h.site_id = p_site and h.no_cameras) then '|sin' else '' end)
$$;
revoke all on function private.site_marks_stamp(uuid) from public, anon, authenticated;

-- Dueña de quién ve las entradas y cámaras de un sitio, y de qué trae cada una. Las quitadas solo le llegan a quien puede volver a ponerlas.
-- Es `stable`: la lista y la marca salen de la misma foto de la base.
create or replace function public.site_marks_view(p_site uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_edits boolean := private.photo_manages_site(p_site);
begin
  if not private.can_see_rounds(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'puede', v_edits,
    'marca', private.site_marks_stamp(p_site),
    'sin_camaras', exists (select 1 from public.site_marks_sheets h where h.site_id = p_site and h.no_cameras),
    'marcas', coalesce((
      select jsonb_agg(jsonb_build_object('id', m.id, 'kind', m.kind, 'name', m.name, 'lat', m.lat, 'lng', m.lng, 'heading', m.heading,
                                          'range_m', m.range_m, 'active', m.active) order by m.sort_order, m.created_at, m.id)
        from public.site_marks m where m.site_id = p_site and (m.active or v_edits)), '[]'::jsonb));
end $$;
revoke all on function public.site_marks_view(uuid) from public, anon;
grant execute on function public.site_marks_view(uuid) to authenticated;

-- Guarda las entradas y cámaras de un sitio: pone, mueve, cambia, ordena y quita, todo o nada. [p_no_cameras]: el sitio no tiene cámaras; nulo no
-- dice nada. [p_seen]: la marca que dio public.site_marks_view. Si otra persona cambió algo mientras tanto no se guarda nada y se dice; repetir un
-- envío que ya entró contesta que sí. El lugar viaja solo en las nuevas y en las que se movieron: ahí se mira qué tan lejos queda del sitio.
create or replace function public.save_site_marks(p_site uuid, p_marks jsonb, p_no_cameras boolean, p_seen text) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_company uuid;
  v_item jsonb;
  v_i int := 0;
  v_id uuid;
  v_name text;
  v_kind text;
  v_active boolean;
  v_heading double precision;
  v_range double precision;
  v_lat double precision;
  v_lng double precision;
  v_far integer;
  old public.site_marks%rowtype;
  v_seen_ids uuid[] := '{}';
  v_before text;
  v_after text;
  v_had int;
  v_has int;
  v_cameras int;
  v_said boolean;
  v_new int := 0;
  v_moved int := 0;
  v_changed int := 0;
  v_off int := 0;
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if jsonb_typeof(coalesce(p_marks, 'null'::jsonb)) <> 'array' or jsonb_array_length(p_marks) > 500 then
    raise exception 'lista de entradas y cámaras inválida' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('patrol-points:' || p_site::text, 0));
  select company_id into v_company from public.sites where id = p_site;
  v_before := private.site_marks_stamp(p_site);
  v_said := exists (select 1 from public.site_marks_sheets where site_id = p_site and no_cameras);
  select count(*) into v_had from public.site_marks where site_id = p_site and active;

  for v_item in select * from jsonb_array_elements(p_marks) loop
    v_i := v_i + 1;
    v_name := btrim(coalesce(v_item->>'name', ''));
    if length(v_name) not between 2 and 40 then
      raise exception 'El nombre «%» debe tener entre 2 y 40 letras.', v_name using errcode = '22023', detail = coalesce(v_item->>'id', '');
    end if;
    v_id := private.try_uuid(v_item->>'id');
    if v_id is null then
      raise exception '«%» viene sin su id', v_name using errcode = '22023';
    end if;
    if v_id = any (v_seen_ids) then
      raise exception '«%» viene dos veces en la lista', v_name using errcode = '22023';
    end if;
    v_seen_ids := v_seen_ids || v_id;
    v_kind := v_item->>'kind';
    if v_kind is null or v_kind not in ('entrada', 'salida', 'ambas', 'camara') then
      raise exception '«%» no dice si es entrada, salida o cámara', v_name using errcode = '22023';
    end if;
    v_heading := (v_item->>'heading')::double precision;
    if v_heading is null or not (v_heading >= 0 and v_heading < 360) then
      raise exception '«%» no dice hacia dónde mira', v_name using errcode = '22023';
    end if;
    v_range := case when v_kind = 'camara' then (v_item->>'range_m')::double precision end;
    if v_kind = 'camara' and (v_range is null or not v_range between 3 and 150) then
      raise exception 'El alcance de «%» va de 3 a 150 metros.', v_name using errcode = '22023', detail = v_id::text;
    end if;
    v_active := coalesce((v_item->>'active')::boolean, true);
    v_lat := (v_item->>'lat')::double precision;
    v_lng := (v_item->>'lng')::double precision;
    if v_lat is not null or v_lng is not null then
      v_far := private.patrol_check_place(p_site, v_lat, v_lng);
      if v_far is not null then
        raise exception 'Ese lugar queda a % m del sitio. Póngalo más cerca.', to_char(v_far, 'FM999,999,999') using errcode = '22023', detail = v_id::text;
      end if;
    end if;
    select * into old from public.site_marks where id = v_id;
    if old.site_id <> p_site then
      raise exception '«%» no es de este sitio', v_name using errcode = '22023';
    end if;
    if old.id is null then
      if v_lat is null then
        raise exception 'Falta el lugar de «%»', v_name using errcode = '22023';
      end if;
      insert into public.site_marks (id, company_id, site_id, kind, name, lat, lng, heading, range_m, sort_order, active)
      values (v_id, v_company, p_site, v_kind, v_name, v_lat, v_lng, v_heading, v_range, v_i, v_active);
      v_new := v_new + 1;
    else
      if old.active <> v_active then
        if v_active then v_new := v_new + 1; else v_off := v_off + 1; end if;
      end if;
      if (coalesce(v_lat, old.lat), coalesce(v_lng, old.lng)) is distinct from (old.lat, old.lng) then v_moved := v_moved + 1; end if;
      if (v_kind, v_name, v_heading, v_range) is distinct from (old.kind, old.name, old.heading, old.range_m) then v_changed := v_changed + 1; end if;
      update public.site_marks
         set kind = v_kind, name = v_name, lat = coalesce(v_lat, lat), lng = coalesce(v_lng, lng), heading = v_heading, range_m = v_range,
             sort_order = v_i, active = v_active, updated_at = now()
       where id = v_id
         and (kind, name, lat, lng, heading, range_m, sort_order, active)
             is distinct from (v_kind, v_name, coalesce(v_lat, lat), coalesce(v_lng, lng), v_heading, v_range, v_i, v_active);
    end if;
  end loop;

  select count(*), count(*) filter (where kind = 'camara') into v_has, v_cameras from public.site_marks where site_id = p_site and active;
  if v_has > 60 and v_has > v_had then
    raise exception 'Un sitio puede tener hasta 60 entradas y cámaras.' using errcode = '22023';
  end if;
  -- "No tiene cámaras" y una cámara puesta se contradicen. Quien solo puso una cámara no tiene que acordarse de lo otro: deja de estar dicho.
  if p_no_cameras and v_cameras > 0 then
    raise exception 'Este sitio tiene cámaras puestas. Quítelas antes de decir que no tiene.' using errcode = '22023';
  end if;
  p_no_cameras := coalesce(p_no_cameras, v_said and v_cameras = 0);
  if p_no_cameras <> v_said then
    insert into public.site_marks_sheets (site_id, company_id, no_cameras, said_by) values (p_site, v_company, p_no_cameras, (select auth.uid()))
    on conflict (site_id) do update set no_cameras = excluded.no_cameras, said_by = excluded.said_by, said_at = now();
  end if;
  v_after := private.site_marks_stamp(p_site);
  if v_after = v_before then return; end if;
  if p_seen is distinct from v_before then
    raise exception 'Otra persona cambió las entradas y cámaras de este sitio mientras usted editaba.' using errcode = 'RP001';
  end if;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'site_marks_saved', p_site::text || ' · ' || v_has::text || ' entradas y cámaras'
          || case when v_new > 0 then ' · puestas ' || v_new else '' end
          || case when v_moved > 0 then ' · movidas ' || v_moved else '' end
          || case when v_changed > 0 then ' · cambiadas ' || v_changed else '' end
          || case when v_off > 0 then ' · quitadas ' || v_off else '' end
          || case when p_no_cameras and not v_said then ' · dijo que no hay cámaras' when v_said and not p_no_cameras then ' · ya no dice que no hay cámaras' else '' end);
end $$;
revoke all on function public.save_site_marks(uuid, jsonb, boolean, text) from public, anon;
grant execute on function public.save_site_marks(uuid, jsonb, boolean, text) to authenticated;

-- ─────────── La mudanza: las que venían dentro del modelo 3D pasan a la tabla, una sola vez ───────────
-- El modelo mide en metros al este y al sur, con su giro y su punto de origen en la ubicación del sitio; la tabla, en coordenadas y grados desde el
-- norte. Es la misma cuenta con que la vista pone el modelo sobre el mapa (`_porGrado` en lib/vista/vista_mapa.dart, `haciaPin` en vista_web/modelo.js).
-- Lo que no cabe se ajusta y se dice con el id del sitio, sin nombres ni lugares: este registro es público. Lo que no se puede leer detiene todo.
do $$
declare
  s record;
  q jsonb;
  v_i int;
  v_giro float8;
  v_a float8;
  v_b float8;
  v_name text;
  v_kind text;
  v_range float8;
  v_puestas int;
  v_nombres int;
  v_alcances int;
  v_fuera int;
  v_mal text;
begin
  for s in select id, company_id, lat, lng, survey -> 'modelo' as m from public.sites
            where jsonb_typeof(survey -> 'modelo') = 'object' and survey -> 'modelo' ?| array['marcas', 'camaras'] order by id loop
    v_i := 0; v_puestas := 0; v_nombres := 0; v_alcances := 0; v_fuera := 0;
    v_mal := case
      when jsonb_typeof(coalesce(s.m -> 'marcas', '[]')) not in ('array', 'null') then 'sus marcas no son una lista'
      when coalesce(s.m ->> 'camaras', 'no tiene') <> 'no tiene' then 'no se entiende qué dice de sus cámaras'
      when jsonb_typeof(s.m -> 'marcas') = 'array' and jsonb_array_length(s.m -> 'marcas') > 0
           and (s.lat is null or s.lng is null or jsonb_typeof(s.m #> '{origen,x}') is distinct from 'number' or jsonb_typeof(s.m #> '{origen,z}') is distinct from 'number'
                or jsonb_typeof(coalesce(s.m #> '{origen,giro}', '0')) not in ('number', 'null')) then 'no se sabe dónde queda su modelo' end;
    if v_mal is not null then
      raise exception 'Mudanza de entradas y cámaras, sitio %: %. No se cambió nada.', s.id, v_mal using errcode = '22023';
    end if;
    v_giro := coalesce((s.m #>> '{origen,giro}')::float8, 0);
    for q in select * from jsonb_array_elements(case when jsonb_typeof(s.m -> 'marcas') = 'array' then s.m -> 'marcas' else '[]' end) loop
      v_i := v_i + 1;
      v_kind := q ->> 'tipo';
      v_name := btrim(coalesce(q ->> 'nombre', ''));
      if jsonb_typeof(q) is distinct from 'object' or v_kind is null or v_kind not in ('entrada', 'salida', 'ambas', 'camara') or v_name = ''
         or jsonb_typeof(q -> 'nombre') <> 'string' or jsonb_typeof(q -> 'x') is distinct from 'number' or jsonb_typeof(q -> 'z') is distinct from 'number'
         or jsonb_typeof(coalesce(q -> 'mira', '0')) not in ('number', 'null') or (v_kind = 'camara' and jsonb_typeof(q -> 'alcance') is distinct from 'number') then
        raise exception 'Mudanza de entradas y cámaras, sitio %: la marca número % no se puede leer. No se cambió nada.', s.id, v_i using errcode = '22023';
      end if;
      if length(v_name) > 40 then
        v_name := btrim(left(v_name, 40));
        v_nombres := v_nombres + 1;
      elsif length(v_name) < 2 then  -- "A" pasa a ser "Cámara A"
        v_name := case v_kind when 'entrada' then 'Entrada ' when 'salida' then 'Salida ' when 'ambas' then 'Entrada y salida ' else 'Cámara ' end || v_name;
        v_nombres := v_nombres + 1;
      end if;
      v_range := case when v_kind = 'camara' then least(greatest((q ->> 'alcance')::float8, 3), 150) end;
      if v_range <> (q ->> 'alcance')::float8 then v_alcances := v_alcances + 1; end if;
      v_a := (q ->> 'x')::float8 - (s.m #>> '{origen,x}')::float8;
      v_b := (q ->> 'z')::float8 - (s.m #>> '{origen,z}')::float8;
      -- Más de 60 no caben activas: las que sobran entran quitadas, para que no se pierda ninguna.
      if v_puestas >= 60 then v_fuera := v_fuera + 1; end if;
      insert into public.site_marks (company_id, site_id, kind, name, lat, lng, heading, range_m, sort_order, active)
      values (s.company_id, s.id, v_kind, v_name,
              s.lat - (v_a * sin(v_giro) + v_b * cos(v_giro)) / 110540,
              s.lng + (v_a * cos(v_giro) - v_b * sin(v_giro)) / (111320 * cos(radians(s.lat))),
              ((round((180 - degrees(coalesce((q ->> 'mira')::float8, 0) - v_giro))::numeric, 4) % 360 + 360) % 360)::float8, v_range, v_i, v_puestas < 60);
      v_puestas := v_puestas + 1;
    end loop;
    if s.m ->> 'camaras' = 'no tiene' then
      if exists (select 1 from public.site_marks where site_id = s.id and kind = 'camara' and active) then
        raise exception 'Mudanza de entradas y cámaras, sitio %: dice que no tiene cámaras y trae una. No se cambió nada.', s.id using errcode = '22023';
      end if;
      insert into public.site_marks_sheets (site_id, company_id, no_cameras) values (s.id, s.company_id, true);
    end if;
    update public.sites set survey = survey #- '{modelo,marcas}' #- '{modelo,camaras}' where id = s.id;
    raise notice 'Sitio %: % entradas y cámaras mudadas; ajustados % nombres y % alcances; % quedaron quitadas por pasar de 60', s.id, v_puestas, v_nombres, v_alcances, v_fuera;
  end loop;
end $$;

-- Desde aquí un modelo guardado nunca trae marcas ni dice si hay cámaras: `survey` lo pueden leer el guarda y el cliente del sitio.
alter table public.sites add constraint sites_modelo_sin_marcas check (not (survey -> 'modelo' ?| array['marcas', 'camaras']));
