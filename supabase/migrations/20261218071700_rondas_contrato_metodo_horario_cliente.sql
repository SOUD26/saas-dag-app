-- Rondas según el contrato v1.2 (/planes/contrato-rondas.md del Project, §6: PR 1 + PR 3 + PR 4 en un solo PR).
-- Solo AGREGA columnas, una tabla de almacenamiento y funciones; nada se borra ni se renombra. Las funciones que usa
-- el APK (patrol_guard_state, patrol_scan) conservan su firma y sus llaves: un APK viejo sigue escaneando QR igual.
--
-- PR 1 · arreglos de lo que ya existía
--   * H3: una sola alerta "Ronda escaneada fuera del sitio" POR RONDA (antes una por escaneo); el detalle dice
--     cuántos puntos y cuáles.
--   * H4: aviso push con sonido al abrirse la ronda ("Toca la ronda") y recordatorio a la mitad del plazo
--     (cola push_enqueue que ya existe; sin cambio nativo).
--   * H5/R10: si el guarda a cargo tiene "Sin señales" abierta, la ronda vencida ESPERA (no sale "Ronda no hecha");
--     se anota una vez en esa alerta. Cuando el teléfono vuelve, los escaneos guardados sin señal llegan con su hora
--     y la ronda se evalúa con ellos.
-- PR 3 · configuración por sitio (patrol_settings), todo con un valor que reproduce lo de hoy:
--   * method: 'qr' (lo de hoy) | 'photo'; 'nfc' queda reservado en la columna (no se puede elegir todavía).
--     Sitios que ya existían quedan en 'qr'. No hay método por defecto al encender: se elige.
--   * schedule_mode: 'fixed' (cada N min, lo de hoy) | 'random' (mínimo de rondas por turno + espacio mínimo).
--     Aleatorio con garantía: el turno (shift_hours, desde las 06:00 de Guatemala) se parte en tantos tramos como
--     rondas mínimas y el servidor sortea UNA ronda en cada tramo, nunca antes de min_gap_minutes desde la anterior.
--     El sorteo usa una semilla secreta del sitio (random_seed): el guarda no puede predecir la hora.
--   * gps_mode: 'validate' (fuera del radio = no cuenta + una alerta por ronda) | 'record' (cuenta siempre, pero se
--     guarda la ubicación de cada escaneo o foto; solo alerta GPS falso y hora vieja).
--     La distancia se mide al PUNTO si el punto tiene su lugar marcado ("Marcar este lugar"), si no al centro del
--     sitio (R9/H2). Se descuenta la precisión del GPS (hasta 50 m): solo se rechaza lo que de verdad está fuera.
--   * client_view: 'summary' (por defecto: "Rondas de hoy: 5 de 6") | 'detail' (hora, punto y foto; nunca el
--     nombre del guarda). Solo el administrador la cambia.
--   * photo_retention_days: las fotos de ronda se borran a los 30 días (configurable por el administrador).
--   * Las rondas vienen APAGADAS al crear un sitio (no hay fila en patrol_settings hasta que alguien las enciende).
--   * Método foto: el guarda toca el punto, toma la foto con la cámara (sin galería), la foto sube al bucket privado
--     patrol_photos (<empresa>/<sitio>/<id del escaneo>.jpg) y patrol_photo la registra con la misma lógica que el QR.
-- PR 4 · vista del cliente: client_patrol_day (resumen o detalle según client_view).
-- NO entra (va con el núcleo de alertas): la "ronda no hecha" dentro de la cadena de "nadie responde" (PR 2).

-- ---------- 1. Columnas nuevas ----------
alter table public.patrol_settings
  add column if not exists method text check (method in ('qr', 'photo', 'nfc')),
  add column if not exists schedule_mode text not null default 'fixed' check (schedule_mode in ('fixed', 'random')),
  add column if not exists min_rounds_per_shift smallint check (min_rounds_per_shift between 1 and 24),
  add column if not exists min_gap_minutes smallint check (min_gap_minutes between 10 and 720),
  add column if not exists shift_hours smallint not null default 12 check (shift_hours in (8, 12, 24)),
  add column if not exists gps_mode text not null default 'validate' check (gps_mode in ('validate', 'record')),
  add column if not exists client_view text not null default 'summary' check (client_view in ('summary', 'detail')),
  add column if not exists photo_retention_days smallint not null default 30 check (photo_retention_days between 7 and 365),
  add column if not exists random_seed uuid not null default gen_random_uuid();
-- Los sitios que ya tenían rondas siguen con QR (lo único que existía).
update public.patrol_settings set method = 'qr' where method is null;

alter table public.patrol_points
  add column if not exists lat double precision,
  add column if not exists lng double precision,
  add column if not exists radius_m smallint not null default 30 check (radius_m between 10 and 500),
  add column if not exists located_at timestamptz,
  add column if not exists located_by uuid references public.profiles(id) on delete set null,
  add column if not exists located_accuracy_m real;

alter table public.patrol_rounds
  add column if not exists notified_at timestamptz,   -- aviso push "Toca la ronda"
  add column if not exists reminded_at timestamptz,   -- recordatorio a la mitad del plazo
  add column if not exists held_at timestamptz;       -- vencida, esperando a que el teléfono vuelva a reportar

alter table public.patrol_scans
  add column if not exists method text not null default 'qr' check (method in ('qr', 'photo', 'nfc')),
  add column if not exists attempt_round_id uuid references public.patrol_rounds(id) on delete set null,
  add column if not exists point_distance_m real,
  add column if not exists photo_path text,
  add column if not exists photo_deleted_at timestamptz;
create index if not exists patrol_scans_attempt_idx on public.patrol_scans (attempt_round_id) where attempt_round_id is not null;
create index if not exists patrol_scans_photo_idx on public.patrol_scans (created_at)
  where photo_path is not null and photo_deleted_at is null;

-- Nombre del módulo: el QR ya no es obligatorio (H11).
update public.modules set name = 'Rondas', description = 'Rondas de vigilancia por puntos, con QR o con foto en cada punto.'
 where key = 'rondas';

-- ---------- 2. Fotos de ronda: bucket privado ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('patrol_photos', 'patrol_photos', false, 1048576, array['image/jpeg'])
on conflict (id) do nothing;

-- Sube: quien puede hacer la ronda del sitio, en <empresa>/<sitio>/<id>.jpg, mientras ese escaneo no exista
-- (una foto ya registrada no se puede reemplazar).
create or replace function private.can_upload_patrol_photo(p_name text)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select private.patrol_can_scan(s.id)
       and p_name = s.company_id::text || '/' || s.id::text || '/' || private.try_uuid(split_part(storage.filename(p_name), '.', 1))::text || '.jpg'
       and not exists (select 1 from public.patrol_scans x
                        where x.id = private.try_uuid(split_part(storage.filename(p_name), '.', 1)))
      from public.sites s
     where s.id = private.try_uuid((storage.foldername(p_name))[2])
       and s.company_id = private.try_uuid((storage.foldername(p_name))[1])), false)
$$;

-- Ven: administrador de la empresa y supervisor del sitio; el cliente del sitio solo con vista "Detalle".
create or replace function private.can_view_patrol_photo(p_name text)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(
    private.is_admin_of(private.try_uuid((storage.foldername(p_name))[1]))
    or (private.user_role() = 'supervisor'
        and private.site_in(private.try_uuid((storage.foldername(p_name))[2]), private.try_uuid((storage.foldername(p_name))[1]))
        and private.sees_site(private.try_uuid((storage.foldername(p_name))[2])))
    or (private.user_role() = 'client'
        and exists (select 1 from public.sites s join public.patrol_settings ps on ps.site_id = s.id
                     where s.id = private.try_uuid((storage.foldername(p_name))[2])
                       and s.company_id = private.try_uuid((storage.foldername(p_name))[1])
                       and s.client_id = private.user_client() and s.company_id = private.user_company()
                       and ps.client_view = 'detail')),
    false)
$$;

drop policy if exists "patrol_photos: subir" on storage.objects;
create policy "patrol_photos: subir" on storage.objects for insert to authenticated
  with check (bucket_id = 'patrol_photos' and private.can_upload_patrol_photo(name));
drop policy if exists "patrol_photos: ver" on storage.objects;
create policy "patrol_photos: ver" on storage.objects for select to authenticated
  using (bucket_id = 'patrol_photos' and (private.can_view_patrol_photo(name) or private.can_upload_patrol_photo(name)));

-- ---------- 3. Horario aleatorio con garantía ----------
-- Tramo k del turno: [inicio, inicio + largo). Una ronda por tramo, en un minuto sorteado con la semilla secreta del
-- sitio, sin pasarse del tramo (cabe el plazo completo) y nunca antes de "espacio mínimo" desde la anterior.
create or replace function private.patrol_random_slot(p_seed uuid, p_post uuid, p_start timestamptz, p_len_min int,
                                                      p_win int, p_gap int, p_last timestamptz)
returns timestamptz
language sql immutable set search_path = '' as $$
  select least(
           greatest(
             p_start + make_interval(secs => floor(
               (('x' || substr(md5(p_seed::text || '|' || coalesce(p_post::text, 'sitio') || '|' || p_start::text), 1, 8))::bit(32)::bigint
                 / 4294967296.0) * greatest(p_len_min - p_win, 0) * 60)),
             coalesce(p_last + make_interval(mins => p_gap), '-infinity'::timestamptz)),
           p_start + make_interval(mins => greatest(p_len_min - p_win, 0)))
$$;

-- Inicio del tramo que contiene p_at (turnos desde las 06:00 hora de Guatemala).
create or replace function private.patrol_tramo_start(p_at timestamptz, p_shift_hours int, p_min_rounds int)
returns timestamptz
language sql stable set search_path = '' as $$
  with a as (
    select ((date_trunc('day', p_at at time zone private.photo_tz()) + interval '6 hours') at time zone private.photo_tz()) as six,
           (p_shift_hours * 60.0 / greatest(p_min_rounds, 1)) as len
  ), b as (
    select case when p_at < six then six - interval '1 day' else six end as anchor, len from a
  )
  select anchor + make_interval(secs => floor(extract(epoch from (p_at - anchor)) / 60 / len) * len * 60) from b
$$;
revoke execute on function private.patrol_random_slot(uuid, uuid, timestamptz, int, int, int, timestamptz),
  private.patrol_tramo_start(timestamptz, int, int) from public, anon, authenticated;

-- ---------- 4. Crear una ronda (fijo o aleatorio) y avisar al guarda ----------
create or replace function private.patrol_schedule_one(p_site uuid, p_post uuid, p_zoned boolean)
returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.patrol_settings%rowtype;
  z public.patrol_post_settings%rowtype;
  v_guard uuid;
  v_since timestamptz;
  v_last timestamptz;
  v_base timestamptz;
  v_due timestamptz;
  v_every int;
  v_win int;
  v_total int;
  v_id uuid;
  v_len int;
  v_tramo timestamptz;
begin
  select * into s from public.patrol_settings where site_id = p_site and enabled;
  if not found then return null; end if;
  select count(*) into v_total from public.patrol_points
   where site_id = p_site and active and (not p_zoned or post_id is not distinct from p_post);
  if v_total = 0 then return null; end if;
  if exists (select 1 from public.patrol_rounds where site_id = p_site and status = 'pending'
              and post_id is not distinct from p_post) then return null; end if;
  v_every := s.every_minutes;
  v_win := s.window_minutes;
  if p_post is null then
    select d.guard_id, d.since into v_guard, v_since from private.photo_duty(p_site) d;
    if v_guard is null then return null; end if;
  else
    select * into z from public.patrol_post_settings where post_id = p_post;
    v_every := coalesce(z.every_minutes, v_every);
    v_win := least(coalesce(z.window_minutes, v_win), v_every);
    select min(x.since) into v_since from private.patrol_people(p_site, p_post) x;
    if v_since is null then return null; end if;
    select x.person_id into v_guard from private.patrol_people(p_site, p_post) x order by x.since desc limit 1;
  end if;
  select max(due_at) into v_last from public.patrol_rounds
   where site_id = p_site and status <> 'cancelled' and post_id is not distinct from p_post and zoned = p_zoned;

  if s.schedule_mode = 'random' and coalesce(s.min_rounds_per_shift, 0) > 0 then
    -- Aleatorio: una ronda sorteada en cada tramo del turno.
    v_len := floor(s.shift_hours * 60.0 / s.min_rounds_per_shift)::int;
    v_win := least(v_win, v_len);
    v_tramo := private.patrol_tramo_start(now(), s.shift_hours, s.min_rounds_per_shift);
    if v_last is not null and v_last >= v_tramo then return null; end if;   -- este tramo ya tuvo su ronda
    v_due := private.patrol_random_slot(s.random_seed, p_post, v_tramo, v_len, v_win, coalesce(s.min_gap_minutes, 10), v_last);
    v_due := greatest(v_due, coalesce(s.enabled_at, v_due));
    if v_due > now() then return null; end if;
    if v_due + make_interval(mins => v_win) < now() then v_due := now(); end if;
  else
    if p_post is null then
      v_base := greatest(v_since, coalesce(s.enabled_at, v_since), coalesce(v_last, '-infinity'::timestamptz));
    else
      -- La ronda sigue al puesto: un relevo no reinicia el reloj (se cuenta desde la última ronda del puesto).
      v_base := case when v_last is not null and v_last >= v_since - make_interval(mins => v_every) then v_last else v_since end;
      v_base := greatest(v_base, coalesce(s.enabled_at, v_base));
    end if;
    v_due := v_base + make_interval(mins => v_every);
    if v_due > now() then return null; end if;
    -- La tarea llegó tarde (o el guarda recién entró): la ronda arranca ya y conserva su plazo completo.
    if v_due + make_interval(mins => v_win) < now() then v_due := now(); end if;
  end if;

  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, points_total)
  values (s.company_id, p_site, p_post, p_zoned, v_guard, v_due, v_due + make_interval(mins => v_win), v_total)
  on conflict (site_id, coalesce(post_id, '00000000-0000-0000-0000-000000000000'::uuid)) where status = 'pending' do nothing
  returning id into v_id;
  if v_id is not null then
    perform private.patrol_notify(v_id, false);
  end if;
  return v_id;
end $$;

-- Aviso push al guarda (y a quien cubre la zona): al abrir la ronda y a la mitad del plazo. Nunca falla la ronda.
create or replace function private.patrol_notify(p_round uuid, p_half boolean)
returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  r public.patrol_rounds%rowtype;
  v_zone text;
  v_left int;
  v_mins int;
  v_method text;
  u uuid;
begin
  begin
    select * into r from public.patrol_rounds where id = p_round and status = 'pending';
    if not found then return; end if;
    select name into v_zone from public.site_posts where id = r.post_id;
    select coalesce(method, 'qr') into v_method from public.patrol_settings where site_id = r.site_id;
    v_mins := greatest(1, ceil(extract(epoch from r.expires_at - now()) / 60)::int);
    select count(*) into v_left from public.patrol_points p
     where p.id in (select private.patrol_round_point_ids(r.id))
       and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id);
    if v_left = 0 then return; end if;
    for u in
      select r.guard_id where not r.zoned or r.post_id is null
      union
      select x.person_id from private.patrol_people(r.site_id, r.post_id) x where r.zoned and r.post_id is not null
    loop
      perform private.push_enqueue(u, r.company_id, 'patrol',
        case when p_half then 'Ronda: quedan ' || v_mins || ' min' else 'Toca la ronda' end || coalesce(' · ' || v_zone, ''),
        case when p_half then 'Faltan ' || v_left || case when v_left = 1 then ' punto.' else ' puntos.' end
             else 'Tiene ' || v_mins || ' min para ' || v_left || case when v_left = 1 then ' punto' else ' puntos' end
                  || case when v_method = 'photo' then ' (foto en cada punto).' else ' (QR en cada punto).' end end,
        'patrol:' || r.id || case when p_half then ':mitad' else '' end,
        jsonb_build_object('site_id', r.site_id, 'round_id', r.id), make_interval(mins => v_mins));
    end loop;
    if p_half then
      update public.patrol_rounds set reminded_at = now() where id = r.id;
    else
      update public.patrol_rounds set notified_at = now() where id = r.id;
    end if;
  exception when others then
    raise warning 'patrol_notify: %', sqlerrm;   -- un aviso que no sale nunca impide la ronda
  end;
end $$;
revoke execute on function private.patrol_schedule_one(uuid, uuid, boolean), private.patrol_notify(uuid, boolean)
  from public, anon, authenticated;

-- ---------- 5. Tarea programada ----------
create or replace function private.patrol_tick()
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  r record;
  v_site record;
  v_scanned int;
  v_total int;
  v_missing text;
  v_prev text;
  v_title text;
  v_when text;
  v_zone text;
  v_by text;
  v_relay text;
  v_silent uuid;
  v_created int := 0;
  v_missed int := 0;
  v_cancelled int := 0;
  v_held int := 0;
  v_n int;
begin
  -- Rondas abiertas de sitios apagados o sin guarda de turno: se cancelan sin alerta.
  update public.patrol_rounds pr set status = 'cancelled', closed_at = now()
   where pr.status = 'pending' and pr.post_id is null
     and (not exists (select 1 from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
                      where ps.site_id = pr.site_id and ps.enabled and private.module_on(st.company_id, 'rondas'))
          or not exists (select 1 from private.photo_duty(pr.site_id)));
  get diagnostics v_cancelled = row_count;
  -- Rondas de zona: sitio apagado, zonas apagadas, puesto quitado, o puesto sin nadie hace 15 min (sin alerta de
  -- ronda: ya existe la de "Puesto sin guarda"). Los 15 min evitan cancelar en el hueco entre entrega y recibo.
  update public.patrol_rounds pr set status = 'cancelled', closed_at = now()
   where pr.status = 'pending' and pr.post_id is not null
     and (not exists (select 1 from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
                      where ps.site_id = pr.site_id and ps.enabled and ps.by_zone
                        and private.module_on(st.company_id, 'rondas'))
          or not exists (select 1 from public.site_posts sp where sp.id = pr.post_id and sp.active)
          or (not exists (select 1 from private.patrol_people(pr.site_id, pr.post_id))
              and not exists (select 1 from public.post_handovers h
                               where h.post_id = pr.post_id and h.created_at > now() - interval '15 minutes')));
  get diagnostics v_n = row_count;
  v_cancelled := v_cancelled + v_n;
  -- Quien cubre o recibió el puesto queda a cargo (la alerta va a quien lo tiene al vencer).
  update public.patrol_rounds pr
     set guard_id = (select x.person_id from private.patrol_people(pr.site_id, pr.post_id) x order by x.since desc limit 1)
   where pr.status = 'pending' and pr.post_id is not null
     and exists (select 1 from private.patrol_people(pr.site_id, pr.post_id))
     and not exists (select 1 from private.patrol_people(pr.site_id, pr.post_id) x where x.person_id = pr.guard_id);

  -- Recordatorio a la mitad del plazo (una vez por ronda).
  for r in
    select id from public.patrol_rounds
     where status = 'pending' and reminded_at is null and due_at <= now()
       and now() >= due_at + (expires_at - due_at) / 2 and now() < expires_at
  loop
    perform private.patrol_notify(r.id, true);
  end loop;

  -- Vencidas (5 min de margen para escaneos que llegan tarde por falta de señal).
  for r in
    select * from public.patrol_rounds
     where status = 'pending' and expires_at + interval '5 minutes' < now()
     order by expires_at for update skip locked
  loop
    -- R10: el teléfono del guarda a cargo está "Sin señales": la ronda espera (no se suma otra alerta). Al volver,
    -- sus escaneos guardados llegan con su hora y la ronda se evalúa. Tope de 12 h para no dejarla abierta para siempre.
    select a.id into v_silent from public.alerts a
     where a.source = 'presence' and a.guard_id = r.guard_id and a.title like 'Sin señales%'
       and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed'
     order by a.created_at desc limit 1;
    if v_silent is not null and r.expires_at > now() - interval '12 hours' then
      if r.held_at is null then
        update public.patrol_rounds set held_at = now() where id = r.id;
        update public.alerts
           set detail = coalesce(detail || ' · ', '') || 'Ronda de ' ||
                        to_char(r.due_at at time zone private.photo_tz(), 'HH24:MI') ||
                        ' en espera: se revisa cuando el teléfono vuelva a reportar'
         where id = v_silent and coalesce(detail, '') not like '%Ronda de % en espera%';
      end if;
      v_held := v_held + 1;
      continue;
    end if;
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
    select count(*) into v_total from private.patrol_round_point_ids(r.id);
    select string_agg(p.name, ', ' order by p.sort_order) into v_missing
      from public.patrol_points p
     where p.id in (select private.patrol_round_point_ids(r.id))
       and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id);
    if v_total > 0 and v_scanned >= v_total then
      -- Todo llegó (p. ej. escaneos sin señal que subieron mientras esperaba): hecha, sin alerta.
      update public.patrol_rounds
         set status = 'done', closed_at = now(), points_total = v_total,
             done_at = (select max(scanned_at) from public.patrol_scans where round_id = r.id)
       where id = r.id;
      continue;
    end if;
    update public.patrol_rounds set status = 'missed', closed_at = now(), points_total = v_total where id = r.id;
    v_when := to_char(r.due_at at time zone private.photo_tz(), 'HH24:MI') || ' a ' ||
              to_char(r.expires_at at time zone private.photo_tz(), 'HH24:MI');
    v_title := case when v_scanned = 0 then 'Ronda no hecha' else 'Ronda incompleta' end;
    v_zone := null; v_by := null; v_relay := null;
    if r.post_id is not null then
      select name into v_zone from public.site_posts where id = r.post_id;
      -- Quién escaneó qué, y si hubo relevo durante la ronda (nadie carga la culpa de otro).
      select string_agg(coalesce(pr.full_name, 'Sin nombre') || ' ' || k.n, ', ' order by k.n desc) into v_by
        from (select guard_id, count(distinct point_id) n from public.patrol_scans where round_id = r.id group by guard_id) k
        left join public.profiles pr on pr.id = k.guard_id;
      select string_agg(coalesce(pr.full_name, 'Sin nombre') || ' recibió ' ||
                        to_char(h.created_at at time zone private.photo_tz(), 'HH24:MI'), ', ' order by h.created_at) into v_relay
        from public.post_handovers h left join public.profiles pr on pr.id = h.actor_id
       where h.post_id = r.post_id and h.kind = 'reception' and h.created_at between r.due_at and r.expires_at;
    end if;
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (r.company_id, r.site_id, r.guard_id, 'round', r.id, 'orange',
            v_title || coalesce(' · ' || v_zone, ''),
            'Ronda de ' || v_when || ' · ' || v_scanned || ' de ' || v_total || ' puntos' ||
            coalesce(' · faltan: ' || v_missing, '') ||
            coalesce(' · escanearon: ' || v_by, '') ||
            coalesce(' · relevo: ' || v_relay, '') ||
            case when r.extended_min > 0 then ' · plazo alargado ' || r.extended_min || ' min por relevo' else '' end ||
            case when r.held_at is not null then ' · esperó a que el teléfono volviera a reportar' else '' end)
    on conflict (source, source_id) do nothing;
    v_missed := v_missed + 1;
    -- Dos rondas seguidas sin hacer en la misma zona: roja.
    select status into v_prev from public.patrol_rounds
     where site_id = r.site_id and post_id is not distinct from r.post_id and due_at < r.due_at and status <> 'cancelled'
     order by due_at desc limit 1;
    if v_prev = 'missed' then
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
      values (r.company_id, r.site_id, r.guard_id, 'round', md5(r.id::text || '|red')::uuid, 'red',
              'Dos rondas seguidas sin hacer' || coalesce(' · ' || v_zone, ''),
              'Última ronda: ' || v_when || ' · ' || v_scanned || ' de ' || v_total || ' puntos')
      on conflict (source, source_id) do nothing;
    end if;
  end loop;

  -- Nuevas rondas.
  for v_site in
    select ps.site_id from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
     where ps.enabled and private.module_on(st.company_id, 'rondas')
  loop
    if private.patrol_schedule(v_site.site_id) is not null then v_created := v_created + 1; end if;
  end loop;
  return jsonb_build_object('created', v_created, 'missed', v_missed, 'cancelled', v_cancelled, 'held', v_held);
end $$;
revoke execute on function private.patrol_tick() from public, anon, authenticated;

-- ---------- 6. Registrar un punto (QR o foto): una sola lógica ----------
-- p_point ya resuelto (por el código QR o por el id que manda la foto). Idempotente por p_id.
create or replace function private.patrol_record(p_id uuid, p_point uuid, p_method text, p_photo text,
                                                 p_lat double precision, p_lng double precision,
                                                 p_happened_at timestamptz, p_device_id uuid,
                                                 p_accuracy_m real, p_is_mocked boolean)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  pp public.patrol_points%rowtype;
  v_site public.sites%rowtype;
  s public.patrol_settings%rowtype;
  r public.patrol_rounds%rowtype;
  v_try uuid;
  v_at timestamptz := private.device_time(p_happened_at);
  v_stale boolean := private.device_time_stale(p_happened_at);
  v_dist real;
  v_pdist real;
  v_ref real;
  v_limit int;
  v_outside boolean := false;
  v_reject boolean := false;
  v_validate boolean;
  v_weak boolean := coalesce(p_accuracy_m, 0) > 100;
  v_mocked boolean := coalesce(p_is_mocked, false);
  v_n int;
  v_scanned int := 0;
  v_missing int := 0;
  v_done boolean := false;
  v_review boolean := false;
  v_hm text;
  v_other text;
  v_last_kind text;
  v_last_post uuid;
  v_list text;
  v_cnt int;
begin
  select * into pp from public.patrol_points where id = p_point;
  select * into v_site from public.sites where id = pp.site_id;
  select * into s from public.patrol_settings where site_id = pp.site_id;
  v_validate := coalesce(s.gps_mode, 'validate') = 'validate';
  v_dist := private.photo_distance(v_site.lat, v_site.lng, p_lat, p_lng);
  v_pdist := private.photo_distance(pp.lat, pp.lng, p_lat, p_lng);
  -- R9: con el lugar del punto marcado se mide al punto; si no, al centro del sitio (lo de siempre).
  v_ref := coalesce(v_pdist, v_dist);
  v_limit := case when v_pdist is not null then pp.radius_m else v_site.radius_m end;
  -- Se descuenta la precisión del GPS (hasta 50 m): solo cuenta como "fuera" lo que de verdad está fuera.
  v_outside := v_ref is not null and v_ref - least(coalesce(p_accuracy_m, 0), 50) > v_limit;
  v_reject := v_outside and v_validate;
  v_hm := to_char(v_at at time zone private.photo_tz(), 'DD/MM HH24:MI');

  -- Hora vieja (más de 2 h) o ubicación falsa: se guarda, pero no cuenta para ninguna ronda.
  if not v_stale and not v_mocked then
    select * into r from public.patrol_rounds
     where site_id = pp.site_id and status in ('pending', 'missed')
       and due_at <= v_at and v_at <= expires_at + interval '5 minutes'
       and (not zoned or post_id is not distinct from pp.post_id)
     order by due_at desc limit 1 for update;
    -- Zona ajena: no cuenta. Vale si tiene el puesto ahora, lo cubre, o lo tenía cuando escaneó (cola sin señal).
    if r.id is not null and r.zoned and r.post_id is not null
       and not exists (select 1 from private.patrol_people(pp.site_id, r.post_id) x where x.person_id = v_uid) then
      select h.kind, h.post_id into v_last_kind, v_last_post from public.post_handovers h
       where h.site_id = pp.site_id and h.actor_id = v_uid and h.kind in ('reception', 'delivery')
         and h.created_at <= v_at + interval '5 minutes'
       order by h.created_at desc, h.id desc limit 1;
      if v_last_kind is distinct from 'reception' or v_last_post is distinct from r.post_id then
        select name into v_other from public.site_posts where id = r.post_id;
        r := null;
      end if;
    end if;
  end if;
  v_try := r.id;
  -- Con "Validar GPS", fuera del punto no cuenta (queda anotado contra la ronda que intentó).
  if v_reject then r := null; end if;

  insert into public.patrol_scans (id, company_id, site_id, round_id, attempt_round_id, point_id, guard_id, scanned_at,
                                   lat, lng, distance_m, point_distance_m, outside, offline, device_id, accuracy_m,
                                   is_mocked, time_review, method, photo_path)
  values (p_id, pp.company_id, pp.site_id, r.id, v_try, pp.id, v_uid, v_at, p_lat, p_lng, v_dist, v_pdist, v_outside,
          private.is_offline(p_happened_at), p_device_id, p_accuracy_m, p_is_mocked, v_stale, p_method, p_photo)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return jsonb_build_object('status', 'duplicate');
  end if;

  if v_mocked then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'red', 'Ronda escaneada con ubicación falsa',
            pp.name || ' · el teléfono marcó la ubicación como simulada · ' || v_hm || ' · no cuenta para la ronda')
    on conflict (source, source_id) do nothing;
  elsif v_stale then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'orange', 'Escaneo de ronda con hora por revisar',
            pp.name || ' · el teléfono declaró una hora de hace más de 2 horas · no cuenta para la ronda hasta que alguien lo revise')
    on conflict (source, source_id) do nothing;
  elsif v_outside and v_validate then
    -- H3: UNA alerta por ronda (o por escaneo si no hubo ronda), con todos los puntos fuera.
    select count(*), string_agg(p.name || ' (' || round(coalesce(x.point_distance_m, x.distance_m))::int || ' m)', ', '
                                order by x.scanned_at)
      into v_cnt, v_list
      from public.patrol_scans x join public.patrol_points p on p.id = x.point_id
     where x.outside and x.round_id is null and ((v_try is not null and x.attempt_round_id = v_try) or x.id = p_id);
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round',
            case when v_try is null then p_id else md5(v_try::text || '|outside')::uuid end, 'orange',
            'Ronda escaneada fuera del sitio',
            case when v_cnt = 1 then '1 punto' else v_cnt || ' puntos' end || ' fuera del lugar: ' || v_list ||
            ' · límite ' || v_limit || ' m' || case when v_pdist is not null then ' del punto' else ' del sitio' end ||
            ' · no cuentan para la ronda · último ' || v_hm)
    on conflict (source, source_id) do update
      set detail = excluded.detail
      where public.alerts.resolved_at is null and public.alerts.reviewed_at is null;
  elsif v_validate and v_ref is null then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'yellow', 'Escaneo de ronda sin ubicación',
            pp.name || ' · el teléfono no dio ubicación · ' || v_hm || ' · cuenta, pero queda por revisar')
    on conflict (source, source_id) do nothing;
  elsif v_validate and v_weak then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'yellow', 'Escaneo de ronda con ubicación imprecisa',
            pp.name || ' · precisión de ' || round(p_accuracy_m)::int || ' m: no es prueba de presencia · ' || v_hm)
    on conflict (source, source_id) do nothing;
  end if;

  if r.id is not null then
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
    select count(*) into v_missing from public.patrol_points p
     where p.id in (select private.patrol_round_point_ids(r.id))
       and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id);
    if v_missing = 0 then
      if r.status = 'pending' then
        v_done := true;
        update public.patrol_rounds
           set status = 'done', done_at = v_at, closed_at = coalesce(closed_at, now()),
               points_total = (select count(*) from private.patrol_round_point_ids(r.id))
         where id = r.id;
      else
        -- La ronda ya estaba vencida: NO se cierra sola con la hora del teléfono.
        -- La alerta sigue abierta y queda anotada para que un supervisor o administrador decida.
        v_review := true;
        update public.alerts
           set detail = case when detail like '%por revisar%' then detail
                             else coalesce(detail || ' · ', '') || 'Escaneos completos recibidos ' || to_char(now() at time zone private.photo_tz(), 'DD/MM HH24:MI') || ': por revisar' end
         where source = 'round' and source_id in (r.id, md5(r.id::text || '|red')::uuid) and resolved_at is null;
      end if;
    end if;
  end if;
  return jsonb_build_object('status', 'ok', 'point', pp.name, 'outside', v_outside, 'rejected', v_reject,
                            'distance_m', round(v_ref)::int, 'limit_m', v_limit,
                            'in_round', r.id is not null, 'scanned', v_scanned, 'missing', v_missing,
                            'done', v_done, 'review', v_review or v_stale, 'mocked', v_mocked,
                            'other_zone', v_other);
end $$;
revoke execute on function private.patrol_record(uuid, uuid, text, text, double precision, double precision,
  timestamptz, uuid, real, boolean) from public, anon, authenticated;

-- Escaneo de un QR. Misma firma y mismas llaves (APK viejos); ahora usa la lógica común.
create or replace function public.patrol_scan(p_id uuid, p_code text, p_lat double precision default null,
                                              p_lng double precision default null,
                                              p_happened_at timestamptz default null, p_device_id uuid default null,
                                              p_accuracy_m real default null, p_is_mocked boolean default null)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_code text := upper(btrim(coalesce(p_code, '')));
  pp public.patrol_points%rowtype;
begin
  perform private.module_require('rondas');
  if p_id is null then
    raise exception 'falta el id del escaneo' using errcode = '22023';
  end if;
  if exists (select 1 from public.patrol_scans where id = p_id) then
    return jsonb_build_object('status', 'duplicate');
  end if;
  select * into pp from public.patrol_points where code = v_code;
  if not found then
    raise exception 'código no reconocido' using errcode = '22023';
  end if;
  if not private.patrol_can_scan(pp.site_id) then
    raise exception 'este código no es de su sitio' using errcode = '42501';
  end if;
  if not pp.active then
    raise exception 'este punto está desactivado' using errcode = '22023';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = pp.site_id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;
  return private.patrol_record(p_id, pp.id, 'qr', null, p_lat, p_lng, p_happened_at, p_device_id, p_accuracy_m, p_is_mocked);
end $$;

-- Foto de un punto (método foto). La foto se sube ANTES a patrol_photos/<empresa>/<sitio>/<p_id>.jpg.
-- Idempotente por p_id (la cola del teléfono puede mandarla dos veces).
create or replace function public.patrol_photo(p_id uuid, p_point uuid, p_lat double precision default null,
                                               p_lng double precision default null,
                                               p_happened_at timestamptz default null, p_device_id uuid default null,
                                               p_accuracy_m real default null, p_is_mocked boolean default null)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  pp public.patrol_points%rowtype;
  v_path text;
begin
  perform private.module_require('rondas');
  if p_id is null or p_point is null then
    raise exception 'falta el id de la foto o del punto' using errcode = '22023';
  end if;
  if exists (select 1 from public.patrol_scans where id = p_id) then
    return jsonb_build_object('status', 'duplicate');
  end if;
  select * into pp from public.patrol_points where id = p_point;
  if not found or not private.patrol_can_scan(pp.site_id) then
    raise exception 'este punto no es de su sitio' using errcode = '42501';
  end if;
  if not pp.active then
    raise exception 'este punto está desactivado' using errcode = '22023';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = pp.site_id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;
  v_path := pp.company_id::text || '/' || pp.site_id::text || '/' || p_id::text || '.jpg';
  if not exists (select 1 from storage.objects o where o.bucket_id = 'patrol_photos' and o.name = v_path) then
    raise exception 'la foto no se ha subido' using errcode = '22023';
  end if;
  return private.patrol_record(p_id, pp.id, 'photo', v_path, p_lat, p_lng, p_happened_at, p_device_id, p_accuracy_m, p_is_mocked);
end $$;
revoke execute on function public.patrol_photo(uuid, uuid, double precision, double precision, timestamptz, uuid, real, boolean)
  from public, anon;
grant execute on function public.patrol_photo(uuid, uuid, double precision, double precision, timestamptz, uuid, real, boolean)
  to authenticated;

-- ---------- 7. Admin y supervisor: configurar ----------
-- "Marcar este lugar": guarda el GPS del punto (se toma parado ahí). Sin GPS el punto se mide al centro del sitio.
create or replace function public.patrol_point_locate(p_point uuid, p_lat double precision, p_lng double precision,
                                                      p_accuracy_m real default null, p_radius_m integer default null)
returns public.patrol_points
language plpgsql volatile security definer set search_path = '' as $$
declare
  pp public.patrol_points%rowtype;
  v_site public.sites%rowtype;
  v_far real;
begin
  perform private.module_require('rondas');
  select * into pp from public.patrol_points where id = p_point;
  if not found or not private.photo_manages_site(pp.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_lat is null or p_lng is null or p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    raise exception 'ubicación inválida' using errcode = '22023';
  end if;
  if coalesce(p_accuracy_m, 0) > 50 then
    raise exception 'El GPS está impreciso (% m). Salga a un lugar abierto y vuelva a intentar.', round(p_accuracy_m)::int
      using errcode = '22023';
  end if;
  if p_radius_m is not null and p_radius_m not between 10 and 500 then
    raise exception 'el radio del punto va de 10 a 500 m' using errcode = '22023';
  end if;
  select * into v_site from public.sites where id = pp.site_id;
  v_far := private.photo_distance(v_site.lat, v_site.lng, p_lat, p_lng);
  if v_far is not null and v_far > greatest(coalesce(v_site.radius_m, 100) * 5, 2000) then
    raise exception 'Ese lugar queda a % m del sitio. Márquelo parado en el punto.', round(v_far)::int using errcode = '22023';
  end if;
  update public.patrol_points
     set lat = p_lat, lng = p_lng, located_accuracy_m = p_accuracy_m, located_at = now(),
         located_by = (select auth.uid()), radius_m = coalesce(p_radius_m, radius_m)
   where id = p_point
  returning * into pp;
  insert into public.audit_log (company_id, actor, action, detail)
  values (pp.company_id, (select auth.uid()), 'patrol_point_located',
          pp.site_id::text || ' · ' || pp.name || ' · radio ' || pp.radius_m || ' m');
  return pp;
end $$;
revoke execute on function public.patrol_point_locate(uuid, double precision, double precision, real, integer) from public, anon;
grant execute on function public.patrol_point_locate(uuid, double precision, double precision, real, integer) to authenticated;

-- Ajustes del sitio. Llaves nuevas (si no vienen, se conservan): method, schedule_mode, min_rounds_per_shift,
-- min_gap_minutes, shift_hours, gps_mode, client_view, photo_retention_days. client_view y la conservación de
-- fotos solo las cambia el administrador. Una pantalla vieja que no manda "method" al encender usa QR (lo de antes).
create or replace function public.save_patrol_settings(p_site uuid, p_data jsonb)
returns public.patrol_settings
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_company uuid;
  old public.patrol_settings%rowtype;
  s public.patrol_settings%rowtype;
  v_en boolean;
  v_zone boolean;
  v_every int;
  v_win int;
  v_method text;
  v_mode text;
  v_min int;
  v_gap int;
  v_hours int;
  v_gps text;
  v_view text;
  v_keep int;
  v_admin boolean;
  v_reset boolean;
begin
  perform private.module_require('rondas');
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select company_id into v_company from public.sites where id = p_site;
  v_admin := private.is_admin_of(v_company);
  select * into old from public.patrol_settings where site_id = p_site;
  v_en := coalesce((p_data->>'enabled')::boolean, old.enabled, false);
  v_zone := coalesce((p_data->>'by_zone')::boolean, old.by_zone, false);
  v_every := coalesce((p_data->>'every_minutes')::int, old.every_minutes, 120);
  v_win := coalesce((p_data->>'window_minutes')::int, old.window_minutes, 30);
  v_method := coalesce(nullif(p_data->>'method', ''), old.method, case when v_en then 'qr' end);
  v_mode := coalesce(nullif(p_data->>'schedule_mode', ''), old.schedule_mode, 'fixed');
  v_min := case when p_data ? 'min_rounds_per_shift' then (p_data->>'min_rounds_per_shift')::int else old.min_rounds_per_shift end;
  v_gap := case when p_data ? 'min_gap_minutes' then (p_data->>'min_gap_minutes')::int else old.min_gap_minutes end;
  v_hours := coalesce((p_data->>'shift_hours')::int, old.shift_hours, 12);
  v_gps := coalesce(nullif(p_data->>'gps_mode', ''), old.gps_mode, 'validate');
  v_view := coalesce(nullif(p_data->>'client_view', ''), old.client_view, 'summary');
  v_keep := coalesce((p_data->>'photo_retention_days')::int, old.photo_retention_days, 30);

  if v_every < 30 or v_every > 720 or v_win < 10 or v_win > 120 or v_win > v_every then
    raise exception 'horario de rondas inválido' using errcode = '22023';
  end if;
  if v_method is not null and v_method not in ('qr', 'photo') then
    raise exception 'ese método de ronda todavía no está disponible' using errcode = '22023';
  end if;
  if v_mode not in ('fixed', 'random') or v_gps not in ('validate', 'record') or v_view not in ('summary', 'detail')
     or v_hours not in (8, 12, 24) then
    raise exception 'opción de rondas inválida' using errcode = '22023';
  end if;
  if v_mode = 'random' then
    if v_min is null or v_min < 1 or v_min > 24 then
      raise exception 'indique cuántas rondas como mínimo por turno (1 a 24)' using errcode = '22023';
    end if;
    v_gap := coalesce(v_gap, 30);
    if v_gap < 10 or v_gap > v_hours * 60 / v_min then
      raise exception 'el espacio mínimo entre rondas no cabe: con % rondas en % h, máximo % min',
        v_min, v_hours, v_hours * 60 / v_min using errcode = '22023';
    end if;
    if v_win > v_hours * 60 / v_min then
      raise exception 'el plazo de cada ronda es más largo que el tramo (% min)', v_hours * 60 / v_min using errcode = '22023';
    end if;
  end if;
  if v_keep < 7 or v_keep > 365 then
    raise exception 'las fotos de ronda se guardan de 7 a 365 días' using errcode = '22023';
  end if;
  if not v_admin and (v_view is distinct from coalesce(old.client_view, 'summary')
                      or v_keep is distinct from coalesce(old.photo_retention_days, 30)) then
    raise exception 'solo el administrador cambia lo que ve el cliente y cuánto se guardan las fotos' using errcode = '42501';
  end if;
  if v_en and not exists (select 1 from public.patrol_points where site_id = p_site and active) then
    raise exception 'agregue al menos un punto antes de encender las rondas' using errcode = '22023';
  end if;
  insert into public.patrol_settings (site_id, company_id, enabled, enabled_at, by_zone, every_minutes, window_minutes,
                                      method, schedule_mode, min_rounds_per_shift, min_gap_minutes, shift_hours,
                                      gps_mode, client_view, photo_retention_days, updated_by)
  values (p_site, v_company, v_en, case when v_en then now() end, v_zone, v_every, v_win,
          v_method, v_mode, v_min, v_gap, v_hours, v_gps, v_view, v_keep, (select auth.uid()))
  on conflict (site_id) do update
    set enabled = excluded.enabled,
        enabled_at = case when excluded.enabled and not public.patrol_settings.enabled then now()
                          when not excluded.enabled then null else public.patrol_settings.enabled_at end,
        by_zone = excluded.by_zone,
        every_minutes = excluded.every_minutes, window_minutes = excluded.window_minutes,
        method = excluded.method, schedule_mode = excluded.schedule_mode,
        min_rounds_per_shift = excluded.min_rounds_per_shift, min_gap_minutes = excluded.min_gap_minutes,
        shift_hours = excluded.shift_hours, gps_mode = excluded.gps_mode, client_view = excluded.client_view,
        photo_retention_days = excluded.photo_retention_days,
        updated_at = now(), updated_by = excluded.updated_by
  returning * into s;
  -- Cambiar el modo de zonas, el método o el tipo de horario cancela las rondas abiertas sin alerta:
  -- las nuevas salen ya con lo correcto.
  v_reset := not v_en or v_zone is distinct from coalesce(old.by_zone, false)
             or v_method is distinct from old.method or v_mode is distinct from coalesce(old.schedule_mode, 'fixed');
  if v_reset then
    update public.patrol_rounds set status = 'cancelled', closed_at = now() where site_id = p_site and status = 'pending';
  end if;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'patrol_settings_saved',
          p_site::text || ' · ' || case when v_en then 'encendidas' else 'apagadas' end ||
          coalesce(' · ' || case v_method when 'photo' then 'foto' when 'qr' then 'QR' else v_method end, '') ||
          case when v_zone then ' · por zona' else '' end ||
          case when v_mode = 'random' then ' · aleatorio mín. ' || v_min || ' por turno de ' || v_hours || ' h, separación ' || v_gap || ' min'
               else ' · cada ' || v_every || ' min' end ||
          ' · plazo ' || v_win || ' min · GPS ' || case when v_gps = 'validate' then 'validado' else 'solo registrado' end ||
          ' · cliente ' || case when v_view = 'detail' then 'detalle' else 'resumen' end);
  return s;
end $$;

-- Resumen para la ficha del sitio. Llaves de antes intactas; agrega la configuración nueva.
create or replace function public.patrol_status(p_site uuid)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  s public.patrol_settings%rowtype;
  r public.patrol_rounds%rowtype;
  v_points int;
  v_scanned int := 0;
  v_zoned boolean;
begin
  perform private.module_require('rondas');
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into s from public.patrol_settings where site_id = p_site;
  v_zoned := coalesce(s.by_zone, false);
  select count(*) into v_points from public.patrol_points where site_id = p_site and active;
  select * into r from public.patrol_rounds
   where site_id = p_site and status <> 'cancelled' and (not v_zoned or post_id is null)
   order by due_at desc limit 1;
  if found then
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
  end if;
  return jsonb_build_object(
    'enabled', coalesce(s.enabled, false), 'points', v_points, 'by_zone', v_zoned,
    'every_minutes', coalesce(s.every_minutes, 120), 'window_minutes', coalesce(s.window_minutes, 30),
    'method', s.method, 'schedule_mode', coalesce(s.schedule_mode, 'fixed'),
    'min_rounds_per_shift', s.min_rounds_per_shift, 'min_gap_minutes', s.min_gap_minutes,
    'shift_hours', coalesce(s.shift_hours, 12), 'gps_mode', coalesce(s.gps_mode, 'validate'),
    'client_view', coalesce(s.client_view, 'summary'), 'photo_retention_days', coalesce(s.photo_retention_days, 30),
    'last_status', r.status, 'last_due_at', r.due_at, 'last_expires_at', r.expires_at,
    'last_scanned', v_scanned, 'last_total', r.points_total,
    'general_points', (select count(*) from public.patrol_points where site_id = p_site and active and post_id is null),
    'zones', coalesce((
      select jsonb_agg(jsonb_build_object(
               'post_id', sp.id, 'name', sp.name,
               'points', (select count(*) from public.patrol_points p where p.post_id = sp.id and p.active),
               'every_minutes', z.every_minutes, 'window_minutes', z.window_minutes,
               'last_status', lr.status, 'last_due_at', lr.due_at, 'last_expires_at', lr.expires_at,
               'last_total', lr.points_total,
               'last_scanned', (select count(distinct x.point_id) from public.patrol_scans x where x.round_id = lr.id),
               'guard_name', (select full_name from public.profiles where id = lr.guard_id))
             order by sp.sort_order, sp.created_at)
        from public.site_posts sp
        left join public.patrol_post_settings z on z.post_id = sp.id
        left join lateral (select * from public.patrol_rounds x
                            where x.post_id = sp.id and x.zoned and x.status <> 'cancelled'
                            order by x.due_at desc limit 1) lr on true
       where sp.site_id = p_site and sp.active), '[]'::jsonb));
end $$;

-- ---------- 8. Guarda (y quien cubre) ----------
-- Misma firma y llaves de siempre (APK viejos). Agrega: method ('qr'/'photo'), photo_prefix (carpeta de las fotos),
-- gps_mode, y por punto su lugar (lat, lng, radius_m) para avisar al guarda ANTES de enviar si está lejos,
-- y "retry" si el servidor rechazó su último intento en ese punto por estar fuera.
create or replace function public.patrol_guard_state(p_site uuid)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.patrol_settings%rowtype;
  r public.patrol_rounds%rowtype;
  v_post uuid;
begin
  perform private.module_require('rondas');
  if not private.patrol_can_scan(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into s from public.patrol_settings where site_id = p_site;
  if not found or not s.enabled then
    return jsonb_build_object('enabled', false, 'server_time', now(), 'round', null);
  end if;
  perform private.patrol_schedule(p_site);   -- respaldo si la tarea programada no corrió
  if s.by_zone then
    v_post := private.patrol_my_post(p_site);
    if v_post is not null then
      select * into r from public.patrol_rounds
       where site_id = p_site and post_id = v_post and zoned and status = 'pending' and due_at <= now()
       order by due_at desc limit 1;
    end if;
    if r.id is null then
      select * into r from public.patrol_rounds
       where site_id = p_site and post_id is null and zoned and status = 'pending' and due_at <= now()
       order by due_at desc limit 1;
    end if;
  else
    select * into r from public.patrol_rounds
     where site_id = p_site and status = 'pending' and due_at <= now() order by due_at desc limit 1;
  end if;
  if r.id is null then
    return jsonb_build_object('enabled', true, 'server_time', now(), 'round', null,
                              'method', coalesce(s.method, 'qr'), 'gps_mode', s.gps_mode,
                              'photo_prefix', s.company_id::text || '/' || p_site::text);
  end if;
  return jsonb_build_object('enabled', true, 'server_time', now(),
    'method', coalesce(s.method, 'qr'), 'gps_mode', s.gps_mode,
    'photo_prefix', s.company_id::text || '/' || p_site::text,
    'round', jsonb_build_object(
    'id', r.id, 'due_at', r.due_at, 'expires_at', r.expires_at,
    'post_name', (select name from public.site_posts where id = r.post_id),
    'points', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'instructions', p.instructions, 'h', md5(p.code),
        'lat', p.lat, 'lng', p.lng, 'radius_m', p.radius_m,
        'done', exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id),
        'retry', not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id)
                 and exists (select 1 from public.patrol_scans x
                              where x.attempt_round_id = r.id and x.point_id = p.id and x.round_id is null and x.outside))
        order by p.sort_order, p.created_at)
      from public.patrol_points p where p.id in (select private.patrol_round_point_ids(r.id))), '[]'::jsonb),
    'others', case when r.zoned then coalesce((
      select jsonb_agg(jsonb_build_object('h', md5(p.code), 'post', coalesce(sp.name, 'Todo el sitio')))
        from public.patrol_points p left join public.site_posts sp on sp.id = p.post_id
       where p.site_id = p_site and p.active and p.id not in (select private.patrol_round_point_ids(r.id))), '[]'::jsonb)
      else '[]'::jsonb end));
end $$;

-- ---------- 9. Cliente: rondas del día (PR 4) ----------
-- Resumen (por defecto): cuántas rondas se hicieron. Detalle: además hora, punto y foto de cada ronda.
-- Nunca el nombre del guarda. Solo la cuenta del cliente dueño del sitio.
create or replace function public.client_patrol_day(p_site uuid, p_day date default null)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_client uuid := private.user_client();
  v_co uuid := private.user_company();
  s public.patrol_settings%rowtype;
  v_day date := coalesce(p_day, (now() at time zone private.photo_tz())::date);
  v_from timestamptz;
  v_to timestamptz;
begin
  perform private.module_require('rondas');
  if private.user_role() is distinct from 'client' or v_client is null or v_co is null
     or not exists (select 1 from public.sites st where st.id = p_site and st.client_id = v_client
                      and st.company_id = v_co and st.active and st.status = 'approved') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_day < (now() at time zone private.photo_tz())::date - 90 then
    raise exception 'solo se muestran los últimos 90 días' using errcode = '22023';
  end if;
  select * into s from public.patrol_settings where site_id = p_site;
  v_from := v_day::timestamp at time zone private.photo_tz();
  v_to := (v_day + 1)::timestamp at time zone private.photo_tz();
  return jsonb_build_object(
    'enabled', coalesce(s.enabled, false), 'view', coalesce(s.client_view, 'summary'), 'day', v_day,
    'done', (select count(*) from public.patrol_rounds r
              where r.site_id = p_site and r.due_at >= v_from and r.due_at < v_to and r.status = 'done'),
    'missed', (select count(*) from public.patrol_rounds r
                where r.site_id = p_site and r.due_at >= v_from and r.due_at < v_to and r.status = 'missed'),
    'pending', (select count(*) from public.patrol_rounds r
                 where r.site_id = p_site and r.due_at >= v_from and r.due_at < v_to and r.status = 'pending'),
    'rounds', case when coalesce(s.client_view, 'summary') = 'detail' then coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', r.id, 'due_at', r.due_at, 'status', r.status, 'done_at', r.done_at,
               'zone', (select name from public.site_posts where id = r.post_id),
               'total', r.points_total,
               'points', coalesce((
                 select jsonb_agg(jsonb_build_object(
                          'name', p.name, 'at', x.scanned_at, 'method', x.method,
                          'photo', case when x.photo_deleted_at is null then x.photo_path end)
                        order by x.scanned_at)
                   from (select distinct on (point_id) * from public.patrol_scans
                          where round_id = r.id order by point_id, scanned_at) x
                   join public.patrol_points p on p.id = x.point_id), '[]'::jsonb))
             order by r.due_at desc)
        from public.patrol_rounds r
       where r.site_id = p_site and r.due_at >= v_from and r.due_at < v_to and r.status <> 'cancelled'), '[]'::jsonb)
      else '[]'::jsonb end);
end $$;
revoke execute on function public.client_patrol_day(uuid, date) from public, anon;
grant execute on function public.client_patrol_day(uuid, date) to authenticated;

-- ---------- 10. Conservación de fotos de ronda (30 días por defecto) ----------
-- La Edge Function photo-cleanup borra lo que devuelve este lote y lo marca con photo_cleanup_done.
create or replace function public.photo_cleanup_batch(p_limit integer default 200)
returns table (kind text, id uuid, bucket text, path text)
language sql stable security definer set search_path = '' as $$
  (select 'report', t.id, 'photo_reports', t.photo_path
   from public.photo_tasks t
   join public.sites s on s.id = t.site_id
   where t.photo_path is not null and t.photo_deleted_at is null and not t.keep
     and t.closed_at < now() - make_interval(days => s.photo_retention_days)
   order by t.closed_at
   limit p_limit)
  union all
  (select 'visitor_doc', e.id, 'visitor_docs', e.doc_photo_path
   from public.access_entries e
   join public.sites s on s.id = e.site_id
   where e.doc_photo_path is not null
     and coalesce(e.doc_photo_at, e.entered_at) < now() - make_interval(days => s.photo_retention_days)
   order by coalesce(e.doc_photo_at, e.entered_at)
   limit p_limit)
  union all
  (select 'patrol', x.id, 'patrol_photos', x.photo_path
   from public.patrol_scans x
   left join public.patrol_settings ps on ps.site_id = x.site_id
   where x.photo_path is not null and x.photo_deleted_at is null
     and x.created_at < now() - make_interval(days => coalesce(ps.photo_retention_days, 30))
   order by x.created_at
   limit p_limit)
$$;

-- Se agrega p_patrols (con valor por defecto): la función de borrado vieja sigue funcionando con dos listas.
drop function if exists public.photo_cleanup_done(uuid[], uuid[]);
create or replace function public.photo_cleanup_done(p_reports uuid[], p_entries uuid[], p_patrols uuid[] default '{}')
returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_n int := 0;
  v_p int := 0;
  r record;
begin
  update public.photo_tasks set photo_deleted_at = now()
   where id = any (coalesce(p_reports, '{}')) and photo_deleted_at is null;
  get diagnostics v_n = row_count;
  for r in
    select e.company_id, count(*) as n from public.access_entries e
    where e.id = any (coalesce(p_entries, '{}')) and e.doc_photo_path is not null
    group by e.company_id
  loop
    insert into public.audit_log (company_id, actor, action, detail)
    values (r.company_id, null, 'visitor_photos_auto_deleted', r.n || ' fotos de documento (plazo vencido)');
  end loop;
  update public.access_entries set doc_photo_path = null, doc_photo_at = null
   where id = any (coalesce(p_entries, '{}')) and doc_photo_path is not null;
  -- Fotos de ronda: el escaneo y su ubicación se conservan (el historial no se borra); solo se marca la foto.
  update public.patrol_scans set photo_deleted_at = now()
   where id = any (coalesce(p_patrols, '{}')) and photo_path is not null and photo_deleted_at is null;
  get diagnostics v_p = row_count;
  return v_n + v_p;
end $$;
revoke execute on function public.photo_cleanup_batch(integer), public.photo_cleanup_done(uuid[], uuid[], uuid[])
  from public, anon, authenticated;
grant execute on function public.photo_cleanup_batch(integer), public.photo_cleanup_done(uuid[], uuid[], uuid[])
  to service_role;
