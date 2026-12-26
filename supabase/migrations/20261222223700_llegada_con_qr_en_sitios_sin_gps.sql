-- Llegada con QR en sitios sin GPS (contrato de turnos R18, aprobado por Isaac el 22 dic).
-- En un sitio con "Guarda sin ubicación" apagada y QR de entrada creado, quien llega a cubrir o inicia turno escanea el QR.
-- Dueñas: private.site_uses_entry_qr (¿aquí se marca con QR?), private.entry_mode (¿este QR vale?), private.entry_scan_add
-- (qué se guarda y qué alerta sale), private.entry_at (a qué hora llegó). La llegada la sigue marcando private.cover_arrive_do y el inicio, record_verification.
-- Funciona con el APK anterior: no manda p_entry, su llegada vale y sale la naranja.

create table private.site_entry_qr (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  code text not null unique check (length(code) >= 16),
  created_at timestamptz not null default clock_timestamp(),
  created_by uuid references public.profiles(id) on delete set null,
  replaced_at timestamptz
);
create unique index site_entry_qr_one_uq on private.site_entry_qr (site_id) where replaced_at is null;
create index site_entry_qr_site_idx on private.site_entry_qr (site_id);

-- Cada llegada marcada con el QR (o sin poder leerlo). Sin coordenadas: solo a qué distancia estaba y desde cuándo se sabía.
create table private.site_entry_scans (
  id uuid primary key,
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  shift_id uuid references public.shifts(id) on delete set null,
  what text not null check (what in ('cover', 'start')),
  mode text not null check (mode in ('qr', 'no_qr', 'old_app')),
  happened_at timestamptz not null,
  photo_path text,
  distance_m real,
  fix_at timestamptz,
  clock_bad boolean not null default false,  -- el reloj del teléfono no era de fiar: happened_at es la hora en que entró el aviso
  late text,               -- el aviso entró cuando ya no contaba, y por qué ("ya cubría Ana"); null = contó
  created_at timestamptz not null default now()   -- cuándo entró el aviso
);
create index site_entry_scans_shift_idx on private.site_entry_scans (shift_id);
create index site_entry_scans_site_idx on private.site_entry_scans (site_id, happened_at desc);
alter table private.site_entry_qr enable row level security;
alter table private.site_entry_scans enable row level security;
revoke all on private.site_entry_qr, private.site_entry_scans from public, anon, authenticated;

alter table public.shift_events drop constraint shift_events_via_check;
alter table public.shift_events add constraint shift_events_via_check check (via in ('app', 'handover', 'manual', 'qr'));

-- ¿En este sitio la llegada se marca con el QR de la entrada?
create or replace function private.site_uses_entry_qr(p_site uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from private.site_entry_qr q where q.site_id = p_site and q.replaced_at is null)
     and private.site_without_gps(p_site)
$$;

-- ¿Esa ubicación lo pone dentro (true), lejos (false), o no dice nada (null)? En un sitio sin GPS que también tiene apagada
-- "Guarda fuera del puesto", una ubicación lejana no dice nada: puede venir de una antena (tabla de R17).
create or replace function private.site_fix_inside(p_site uuid, p_dist real, p_accuracy real, p_mocked boolean)
returns boolean language sql stable security definer set search_path to '' as $$
  select case when f.i is false and private.site_without_gps(p_site)
                   and not (select l.enabled from private.presence_rule('outside', p_site) l) then null else f.i end
    from (select private.fix_inside(p_dist, (select s.radius_m from public.sites s where s.id = p_site), p_accuracy, p_mocked) as i) f
$$;

-- La hora de una llegada (cubrir o iniciar turno), regla única. Lo que se hizo sin internet conserva su hora aunque llegue horas después,
-- hasta un día; nunca es del futuro. p_at = la hora que marcaba el teléfono al tocar. p_clock = lo que dice de su reloj al enviar:
--   age_s   = cuánto pasó desde el toque, medido con el contador interno de Android, que no cambia si alguien (o el propio Android) mueve la hora;
--   sent    = la hora que marca al enviar: si no es la del servidor, su reloj está mal y se corrige por esa diferencia;
--   good_at = la última vez, antes del toque, que el servidor vio qué hora era con ese teléfono.
-- Con age_s la hora es segura. Sin él (se reinició, o es un APK anterior) una hora anterior a good_at, o del futuro, es imposible: el reloj estaba
-- mal y ya lo corrigieron. Entonces no se inventa: vale la hora en que llegó el aviso (sure = false) y la administración la revisa.
-- p_floor = otro momento que el servidor conoce y que fue antes del toque (cuándo dijo que cubría). Sin ninguno de los dos, se creen 2 horas.
create or replace function private.entry_at(p_at timestamptz, p_clock jsonb default null, p_floor timestamptz default null, out at timestamptz, out sure boolean)
returns record language sql stable set search_path to '' as $$
  select case when x.ok then greatest(least(x.t, now()), now() - interval '24 hours') else now() end, x.ok
    from (select y.t, y.age >= 0 or p_at is null
                   or y.t between coalesce(greatest((p_clock ->> 'good_at')::timestamptz, p_floor), now() - interval '2 hours') - interval '1 minute'
                              and now() + interval '1 minute' as ok
            from (select z.age,
                         case when p_at is null then now()
                              when z.age >= 0 then case when abs(extract(epoch from now() - p_at) - z.age) < 60 then p_at else now() - make_interval(secs => z.age) end
                              when abs(extract(epoch from now() - (p_clock ->> 'sent')::timestamptz)) >= 60 then p_at + (now() - (p_clock ->> 'sent')::timestamptz)
                              else p_at end as t
                    from (select coalesce((p_clock ->> 'age_s')::double precision, -1) as age) z) y) x
$$;

-- La última ubicación que mandó el teléfono: a qué distancia del sitio y de cuándo. Esa hora puede venir del satélite (exacta) o del
-- mismo reloj equivocado (p_tap = lo que marcaba al tocar, p_at = lo que era): en la duda, la más antigua, para no acusar a nadie por un reloj.
create or replace function private.entry_last(p_site uuid, p_entry jsonb, p_at timestamptz, p_tap timestamptz)
returns table (dist real, fix_at timestamptz) language sql stable security definer set search_path to '' as $$
  select case when x.f is not null then x.d end, case when x.d is not null then x.f end
    from (select private.photo_distance((p_entry -> 'last' ->> 'lat')::double precision, (p_entry -> 'last' ->> 'lng')::double precision, s.lat, s.lng)::real as d,
                 case when p_entry -> 'last' ->> 'at' is not null
                      then least((p_entry -> 'last' ->> 'at')::timestamptz, (p_entry -> 'last' ->> 'at')::timestamptz + (p_at - coalesce(p_tap, p_at)), p_at) end as f
            from public.sites s where s.id = p_site) x
$$;

-- Cuándo cancelaron un turno, con la hora del servidor: shifts.updated_at la pone el navegador de quien edita y se mueve con cualquier cambio.
create table private.shift_cancellations (
  shift_id uuid primary key references public.shifts(id) on delete cascade,
  cancelled_at timestamptz not null default now()
);
alter table private.shift_cancellations enable row level security;
revoke all on private.shift_cancellations from public, anon, authenticated;
create or replace function private.shift_cancelled_note() returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if new.cancelled then
    insert into private.shift_cancellations (shift_id) values (new.id)
      on conflict (shift_id) do update set cancelled_at = excluded.cancelled_at;
  end if;
  return null;
end $$;
create trigger trg_shift_cancelled_note after update of cancelled on public.shifts
  for each row when (new.cancelled is distinct from old.cancelled) execute function private.shift_cancelled_note();

-- Cómo marcó en la entrada: 'qr' (el de este sitio, vigente a esa hora), 'bad' (otro QR o uno ya cambiado), 'no_qr' (tocó
-- "No puedo leer el QR") u 'old_app' (una app que todavía no sabe escanear).
create or replace function private.entry_mode(p_site uuid, p_entry jsonb, p_at timestamptz)
returns text language sql stable security definer set search_path to '' as $$
  select case when p_entry is null then 'old_app'
              when nullif(p_entry ->> 'code', '') is null then 'no_qr'
              when exists (select 1 from private.site_entry_qr q
                            where q.site_id = p_site and q.code = upper(p_entry ->> 'code') and (q.replaced_at is null or q.replaced_at > p_at)) then 'qr'
              else 'bad' end
$$;

create or replace function private.entry_alert(a public.alerts)
returns boolean language sql immutable set search_path to '' as $$
  select a.source = 'other' and a.title in ('Llegó sin leer el QR', 'La llegada no cuadra')
$$;

-- La última ubicación que tenía el teléfono, en palabras.
create or replace function private.entry_place_text(p_dist real, p_fix_at timestamptz, p_at timestamptz)
returns text language sql immutable set search_path to '' as $$
  select case when p_dist is null or p_fix_at is null then 'sin ubicación'
              else 'última ubicación a ' || case when p_dist < 1000 then round(p_dist)::text || ' m' else round((p_dist / 1000)::numeric, 1)::text || ' km' end ||
                   case when p_at - p_fix_at < interval '1 minute' then ', en ese momento'
                        when p_at - p_fix_at < interval '1 hour' then ', hace ' || floor(extract(epoch from p_at - p_fix_at) / 60)::int || ' min'
                        when p_at - p_fix_at < interval '48 hours' then ', hace ' || floor(extract(epoch from p_at - p_fix_at) / 3600)::int || ' h'
                        else ', hace ' || floor(extract(epoch from p_at - p_fix_at) / 86400)::int || ' días' end end
$$;

-- Guarda la llegada y, si hace falta, abre su naranja. p_entry->'last' = última ubicación del teléfono {lat, lng, acc, at}.
-- p_late = el aviso entró cuando ya no contaba, y por qué.
create or replace function private.entry_scan_add(p_id uuid, p_user uuid, p_site uuid, p_shift uuid, p_what text, p_mode text,
                                                  p_at timestamptz, p_photo text, p_entry jsonb, p_tap timestamptz, p_sure boolean, p_late text default null)
returns void language plpgsql security definer set search_path to '' as $$
declare
  s public.sites%rowtype;
  p public.profiles%rowtype;
  v_dist real;
  v_fix timestamptz;
  v_far real;
  v_did text;
  v_text text;
  v_open uuid;
  v_n int;
begin
  select * into s from public.sites where id = p_site;
  select * into p from public.profiles where id = p_user;
  select l.dist, l.fix_at into v_dist, v_fix from private.entry_last(p_site, p_entry, p_at, p_tap) l;
  insert into private.site_entry_scans (id, company_id, site_id, user_id, shift_id, what, mode, happened_at, photo_path, distance_m, fix_at, clock_bad, late)
  values (p_id, s.company_id, p_site, p_user, p_shift, p_what, p_mode, p_at, p_photo, v_dist, v_fix, not p_sure, p_late)
  on conflict (id) do nothing;
  if not found then return; end if;
  v_did := coalesce(p.full_name, 'Alguien') || case p_what when 'cover' then ' llegó a cubrir' else ' inició turno' end || ' a las ' || private.hora(s.company_id, p_at);

  if p_mode <> 'qr' then
    v_text := v_did || case p_mode when 'old_app' then ' con una versión de la app que no sabe escanear el QR de la entrada: pídale actualizarla.'
                else ' y no pudo leer el QR de la entrada' || case when p_photo is null then ' (la cámara no abrió: no hay foto).' else ' (tomó una foto de la entrada).' end end
              || ' Teléfono: ' || private.entry_place_text(v_dist, v_fix, p_at) || '. ' || case when p_late is null then 'La llegada vale; revise' else 'Su aviso entró cuando ' || p_late || '. Revise' end || ' que el QR esté puesto y se lea.';
    -- Un QR dañado es un solo problema del sitio: mientras la alerta siga abierta, las llegadas se suman a ella.
    select a.id into v_open from public.alerts a
     where a.site_id = p_site and a.source = 'other' and a.title = 'Llegó sin leer el QR' and a.case_state <> 'closed'
       and a.reviewed_at is null and a.resolved_at is null order by a.created_at limit 1 for update;
    if v_open is not null then
      update public.alerts set repeat_count = repeat_count + 1, last_repeat_at = now() where id = v_open;
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (s.company_id, v_open, p_site, 'Sistema', 'system', 'timeline', left('Otra vez: ' || v_text
                || case when p_photo is not null then ' La foto está en la ficha del sitio, en "QR de la entrada".' else '' end, 600));
    else
      perform private.entry_alert_open(s, p, md5('entry_no_qr|' || p_id::text)::uuid, 'Llegó sin leer el QR', v_text, p_photo);
    end if;
  end if;

  -- ¿Pudo llegar? Lo que falta desde el borde del sitio, descontando 100 m de error (o el que diga el teléfono), a más de 80 km/h no se recorre.
  v_far := v_dist - s.radius_m - greatest(coalesce((p_entry -> 'last' ->> 'acc')::real, 0), 100);
  if v_far > 0 and v_far / greatest(extract(epoch from p_at - v_fix), 1) > 80 / 3.6 then
    perform private.entry_alert_open(s, p, md5('entry_far|' || p_id::text)::uuid, 'La llegada no cuadra',
      v_did || ' en la entrada, pero su teléfono dice: ' || private.entry_place_text(v_dist, v_fix, p_at)
        || '. Desde ahí no pudo llegar a tiempo. Revise si estuvo en el sitio; si alguien tiene una foto del QR, cámbielo.', p_photo);
  end if;
end $$;

-- Abre una de las dos naranjas. Al administrador le avisa private.alert_notify; al supervisor, solo si quien llegó es un guarda.
create or replace function private.entry_alert_open(s public.sites, p public.profiles, p_source uuid, p_title text, p_detail text, p_photo text)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_id uuid;
  v_guard boolean := p.role::text = 'guard';
  u uuid;
begin
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, photo_path)
  values (s.company_id, s.id, case when v_guard then p.id end, 'other', p_source, 'orange', p_title, p_detail, p_photo)
  on conflict (source, source_id) do nothing returning id into v_id;
  if v_id is null or not v_guard then return; end if;
  for u in select r from private.alert_recipients(s.company_id, s.id) r where not exists (
             select 1 from public.profiles x where x.id = r and x.role::text = 'company_admin') loop
    perform private.push_enqueue(u, s.company_id, 'alert', '🟠 ' || p_title, left(s.name || ' · ' || p_detail, 400),
      'alert:' || v_id::text || ':' || u::text, jsonb_build_object('site_id', s.id, 'alert_id', v_id), interval '6 hours');
  end loop;
end $$;

-- ───────── Lo que usan las pantallas ─────────

-- El QR del sitio. Solo administrador y súper admin: el supervisor también cubre y podría marcar desde su casa.
create or replace function public.site_entry_qr(p_site uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare v jsonb;
begin
  if not coalesce((select private.is_admin_of(s.company_id) from public.sites s where s.id = p_site), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select jsonb_build_object('code', q.code, 'created_at', q.created_at, 'by', x.full_name) into v
    from private.site_entry_qr q left join public.profiles x on x.id = q.created_by where q.site_id = p_site and q.replaced_at is null;
  return coalesce(v, '{}'::jsonb) || jsonb_build_object('without_gps', private.site_without_gps(p_site),
    'outside_on', (select l.enabled from private.presence_rule('outside', p_site) l));
end $$;

-- Crear el QR, o cambiarlo: el anterior deja de valer en ese momento.
create or replace function public.site_entry_qr_new(p_site uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  s public.sites%rowtype;
  v_old boolean;
begin
  select * into s from public.sites where id = p_site for update;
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
end $$;

-- Dónde le toca a esta persona marcar con QR: {sitio: md5 del código}. Con el md5 el teléfono comprueba el QR sin internet y no
-- puede inventarse uno. Guarda: sus sitios; quien va a cubrir: a donde va.
create or replace function public.my_entry_qr()
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_object_agg(q.site_id, md5(q.code)), '{}'::jsonb)
    from private.site_entry_qr q
   where q.replaced_at is null
     and q.site_id in (select gs.site_id from public.guard_sites gs where gs.guard_id = (select auth.uid()) and gs.active
                       union select sh.site_id from private.cover_on_way((select auth.uid())) w join public.shifts sh on sh.id = w.shift_id)
     and private.site_uses_entry_qr(q.site_id)
     and private.user_role() is not null
$$;

-- Las llegadas marcadas en la entrada, como las muestran las pantallas: de un turno, o las últimas de un sitio.
create or replace function private.entry_scans_json(p_shift uuid, p_site uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('name', k.full_name, 'what', k.what, 'mode', k.mode, 'at', k.happened_at, 'received_at', k.created_at,
           'clock_bad', k.clock_bad, 'late', k.late, 'no_shift', k.shift_id is null, 'photo_path', k.photo_path,
           'place', private.entry_place_text(k.distance_m, k.fix_at, k.happened_at)) order by k.ord), '[]'::jsonb)
    from (select e.*, x.full_name, row_number() over (order by case when p_shift is not null then e.happened_at end, e.happened_at desc) as ord
            from private.site_entry_scans e left join public.profiles x on x.id = e.user_id
           where e.shift_id = p_shift or (p_shift is null and e.site_id = p_site)
           order by ord limit case when p_shift is null then 10 end) k
$$;

-- Cómo marcaron la llegada en este turno, para el detalle.
create or replace function public.shift_entry_scans(p_shift uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare sh public.shifts%rowtype;
begin
  select * into sh from public.shifts where id = p_shift;
  if not found or not coalesce(private.is_admin_of(sh.company_id) or (private.user_role() = 'supervisor' and private.sees_site(sh.site_id))
                               or private.monitor_company() = sh.company_id, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.entry_scans_json(p_shift, null);
end $$;

-- Las últimas llegadas del sitio, para la tarjeta del QR: también las de quien no tenía un turno cargado, que no salen en ningún detalle.
create or replace function public.site_entry_scans(p_site uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  if not coalesce((select private.is_admin_of(s.company_id) from public.sites s where s.id = p_site), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.entry_scans_json(null, p_site);
end $$;

-- ───────── Funciones de siempre, con el QR ─────────


-- Avisos de configuración y de llegada: naranja, una sola vez, al administrador, sin escalera.
CREATE OR REPLACE FUNCTION private.alert_once(a alerts)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select a.source = 'other' and a.title in ('Sin monitoreo', 'Sitio sin números de emergencia') or private.entry_alert(a)
$function$
;


-- Las de la llegada con QR solo las cierra el administrador: el supervisor también cubre.
CREATE OR REPLACE FUNCTION private.case_admin_only(a alerts)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select (a.case_state = 'escalated' and not coalesce(a.escalated_auto, false)) or private.alert_cut_by_hand(a.id) or private.entry_alert(a)
$function$
;


CREATE OR REPLACE FUNCTION private.can_upload_incident_photo(p_name text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((
    select l.author_id = (select auth.uid())
       and l.category = 'incidente'
       and private.user_role() = 'guard'
       and p_name = l.company_id::text || '/' || l.site_id::text || '/' || l.id::text || '.jpg'
       and exists (select 1 from public.guard_sites gs
                   where gs.site_id = l.site_id and gs.guard_id = (select auth.uid()) and gs.active)
    from public.site_log l
    where l.id = private.try_uuid(split_part(storage.filename(p_name), '.', 1))), false)
  or coalesce((
    select true
    from public.shift_verifications v
    where v.client_id = private.try_uuid(split_part(storage.filename(p_name), '.', 1))
      and v.guard_id = (select auth.uid())
      and v.kind = 'shift_start'
      and v.photo_path = p_name
      and private.user_role() = 'guard'), false)
  -- La foto de la entrada de quien no pudo leer el QR: solo la suya.
  or coalesce((
    select true from private.site_entry_scans x
     where x.id = private.try_uuid(split_part(storage.filename(p_name), '.', 1))
       and x.user_id = (select auth.uid()) and x.photo_path = p_name), false)
$function$
;


-- Registrar la verificación, que nace con su hora: de esa fila sale la llegada del turno. p_proof lo decide solo record_verification:
-- 'gps' = lo dice la ubicación; 'qr' = escaneó la entrada; 'selfie' = sin una ubicación que lo pruebe (si mandó alguna, se conserva).
CREATE OR REPLACE FUNCTION private.register_verification_do(p_site_id uuid, p_device_id uuid, p_kind text, p_method text, p_face_score real, p_matched_guard_id uuid, p_lat double precision, p_lng double precision, p_fallback_reason text, p_photo_path text,
  p_proof text, p_client_id uuid, p_at timestamptz, p_offline boolean)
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
    raise exception 'guarda no asignado a este sitio' using errcode = '42501';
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
end $function$
;


create or replace function public.register_verification(p_site_id uuid, p_device_id uuid, p_kind text, p_method text, p_face_score real,
  p_matched_guard_id uuid, p_lat double precision, p_lng double precision, p_fallback_reason text, p_photo_path text)
returns table (r_id uuid, r_within boolean, r_flagged boolean, r_reason text)
language sql security definer set search_path to '' as $$
  select * from private.register_verification_do(p_site_id, p_device_id, p_kind, p_method, p_face_score, p_matched_guard_id,
                                                 p_lat, p_lng, p_fallback_reason, p_photo_path, 'gps', null, now(), false)
$$;


drop function public.record_verification(uuid, uuid, uuid, text, text, real, uuid, double precision, double precision, text, text, timestamptz, uuid, real);

CREATE OR REPLACE FUNCTION public.record_verification(p_client_id uuid, p_site_id uuid, p_device_id uuid, p_kind text, p_method text, p_face_score real, p_matched_guard_id uuid, p_lat double precision, p_lng double precision, p_fallback_reason text, p_photo_path text, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_phone_key uuid DEFAULT NULL::uuid, p_accuracy_m real DEFAULT NULL::real, p_entry jsonb DEFAULT NULL::jsonb, p_clock jsonb DEFAULT NULL::jsonb)
 RETURNS TABLE(r_id uuid, r_within boolean, r_flagged boolean, r_reason text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_lat double precision := p_lat;
  v_lng double precision := p_lng;
  v public.shift_verifications%rowtype;
  rec record;
  v_co uuid;
  v_strict boolean := false;
  v_site public.sites%rowtype;
  v_dist double precision;
  v_qr_site boolean := false;
  v_proof text := 'gps';   -- qué prueba que está en el puesto: 'gps', 'qr' (la entrada, R18) o 'selfie' (sin ubicación, R5)
  v_entry text;            -- cómo entró con el QR de la entrada (null = aquí no aplica)
  v_at timestamptz;
  v_sure boolean;          -- ¿esa hora es de fiar? Si no, es la de llegada del aviso y queda "Reloj por revisar"
  v_arrival public.shift_events%rowtype;
begin
  if p_client_id is not null then
    select * into v from public.shift_verifications where client_id = p_client_id;
    if found then
      if v.guard_id is distinct from (select auth.uid()) then
        raise exception 'no autorizado' using errcode = '42501';
      end if;
      return query select v.id, v.within_perimeter, v.flagged, v.flag_reason;
      return;
    end if;
  end if;
  select t.at, t.sure into v_at, v_sure from private.entry_at(p_happened_at, p_clock) t;
  select p.company_id into v_co from public.profiles p where p.id = (select auth.uid());
  v_strict := p_kind = 'shift_start' and private.shift_rule(v_co, 'strict_start');

  -- El puesto manda: ya de turno en otro teléfono vivo, desde este no se inicia otro turno.
  if p_kind = 'shift_start' then perform private.duty_phone_guard(p_phone_key); end if;
  -- Candado de teléfonos. Estricto: SIEMPRE se valida (un registro atrasado ya no lo salta).
  if p_kind = 'shift_start' and (v_strict or not private.is_offline(v_at)) then
    if private.phones_required_for(v_co, p_site_id)
       and not exists (select 1 from public.company_phones f
                        where f.company_id = v_co and f.phone_key = p_phone_key and f.status = 'approved')
       and not private.phone_grant_ok(v_co, (select auth.uid()), true) then
      raise exception 'teléfono no registrado' using errcode = '22023';
    end if;
  end if;

  -- Qué prueba que está en el puesto (el GPS y la hora del toque, no los de cuando llegó la señal). Si no está asignado al sitio,
  -- register_verification_do lo rechaza con su mensaje de siempre.
  select s.* into v_site
    from public.sites s join public.guard_sites gs on gs.site_id = s.id
   where s.id = p_site_id and s.active and gs.guard_id = (select auth.uid()) and gs.active;
  if found and p_kind = 'shift_start' then
    v_qr_site := private.site_uses_entry_qr(p_site_id);
    v_dist := private.photo_distance(v_lat, v_lng, v_site.lat, v_site.lng);
    if v_qr_site then
      if coalesce((p_entry ->> 'mocked')::boolean, false) then
        raise exception 'su teléfono está dando una ubicación falsa: quite la app que la cambia e intente de nuevo' using errcode = '22023';
      end if;
      if private.site_fix_inside(p_site_id, v_dist::real, p_accuracy_m, false) is null then
        if (p_entry is null or p_entry ? 'stay') and private.guard_duty_now((select auth.uid())) ->> 'site_id' = p_site_id::text then
          -- "Sigo en el puesto" (R16): no acaba de llegar, así que no hay entrada que escanear. Pero tampoco hay prueba de que siga ahí.
          v_proof := 'selfie';
        else
          v_entry := private.entry_mode(p_site_id, p_entry, v_at);
          if v_entry = 'bad' then
            raise exception 'este QR no es el de la entrada de este sitio' using errcode = '22023';
          end if;
          v_proof := 'qr';
          v_lat := null;
          v_lng := null;
        end if;
      end if;
    elsif v_strict and (v_dist is null or coalesce(p_accuracy_m, 0) > 100) then
      -- Precisión del GPS (en metros) peor que 100 = no sirve: se trata como "sin GPS" (selfie).
      v_proof := 'selfie';
      v_lat := null;
      v_lng := null;
    end if;

    if v_proof = 'selfie' and (p_photo_path is null or p_client_id is null
         or p_photo_path <> v_site.company_id::text || '/' || p_site_id::text || '/' || p_client_id::text || '.jpg') then
      raise exception 'sin ubicación: tome una selfie en el puesto para iniciar el turno' using errcode = '22023';
    end if;
    -- Una ubicación buena y lejos no se acepta: con inicio estricto en todos los sitios (R5) y, donde se marca con QR, siempre (R18).
    -- Se descuenta la precisión que reporta el propio GPS: un error de unos metros no deja el puesto sin abrir.
    if v_proof = 'gps' and (v_strict or v_qr_site) and v_dist - greatest(coalesce(p_accuracy_m, 0), 0) > v_site.radius_m then
      raise exception 'fuera del perímetro del sitio (a % m): debe estar en el puesto para iniciar el turno', round(v_dist)
        using errcode = '22023';
    end if;
  end if;

  select * into rec from private.register_verification_do(p_site_id, p_device_id, p_kind, p_method, p_face_score, p_matched_guard_id,
    v_lat, v_lng, p_fallback_reason, p_photo_path, v_proof, p_client_id, v_at, private.is_offline(v_at));
  if v_proof = 'selfie' then
    update public.alerts
       set photo_path = p_photo_path,
           detail = 'Inició turno SIN ubicación (GPS apagado, sin señal o muy impreciso), con selfie en el puesto. '
                    || case when private.site_without_gps(p_site_id)
                            then (select 'Teléfono: ' || private.entry_place_text(coalesce(l.dist, v_dist::real), case when l.dist is null then v_at else l.fix_at end, v_at)
                                    from private.entry_last(p_site_id, p_entry, v_at, p_happened_at) l) || '. Este sitio trabaja sin GPS: revise la foto.'
                            else 'Se confirma con su primera ubicación; si pasan 10 minutos sin ubicación pasa a roja.' end
     where source = 'verification' and source_id = rec.r_id;
  end if;
  select * into v_arrival from public.shift_events e where e.event = 'arrival' and e.source_id = rec.r_id;
  if v_arrival.id is not null and not v_sure then
    perform private.shift_apply(v_arrival.shift_id, 'clock_flag', 'app', now(), v_arrival.guard_id,
      'El teléfono marcaba ' || private.hora(v_co, p_happened_at) || ' y no se puede comprobar: se anotó la hora en que llegó el aviso.',
      null, v_arrival.id, v_arrival.guard_id, p_site_id, null, null, null, v_arrival.id);
  end if;
  if v_entry is not null then
    perform private.entry_scan_add(coalesce(p_client_id, rec.r_id), (select auth.uid()), p_site_id,
      v_arrival.shift_id, 'start', v_entry, v_at, p_photo_path, p_entry, p_happened_at, v_sure);
  end if;
  return query select rec.r_id, rec.r_within, rec.r_flagged, rec.r_reason;
end $function$
;


-- Selfie sin GPS: en un sitio sin GPS no sale la roja de los 10 minutos (hueco de R5). Y si ahí también está apagada "Guarda fuera del
-- puesto", una ubicación lejana no dice nada (viene de una antena): se sigue esperando una que lo ponga adentro.
CREATE OR REPLACE FUNCTION private.shift_location_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v record;
  b record;
  v_n int := 0;
  v_at timestamptz;
  v_name text;
  v_sname text;
  v_hm text;
  v_out boolean;
begin
  for v in select * from public.shift_verifications where location_state = 'pending' and created_at > now() - interval '2 days' loop
    v_at := coalesce(v.happened_at, v.created_at);
    select g.full_name, s.name into v_name, v_sname
      from public.profiles g, public.sites s where g.id = v.guard_id and s.id = v.site_id;
    select * into b from public.guard_beats x
     where x.guard_id = v.guard_id and x.site_id = v.site_id and x.happened_at >= v_at and x.inside_site is not null
       and (x.inside_site or not private.site_without_gps(v.site_id) or (select l.enabled from private.presence_rule('outside', v.site_id) l))
     order by x.happened_at limit 1;
    v_out := found and not b.inside_site;
    if found and b.inside_site then
      v_hm := private.hora(v.company_id, b.happened_at);
      update public.shift_verifications set location_state = 'confirmed', within_perimeter = true where id = v.id;
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Confirmado solo: la primera ubicación del guarda (' || v_hm || ') está dentro del perímetro.'
       where source = 'verification' and source_id = v.id and reviewed_at is null;
      v_n := v_n + 1;
    elsif v_out then
      v_hm := private.hora(v.company_id, b.happened_at);
      update public.shift_verifications set location_state = 'outside' where id = v.id;
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Pasó a roja: su primera ubicación (' || v_hm || ') está fuera del perímetro.'
       where source = 'verification' and source_id = v.id and reviewed_at is null;
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, photo_path)
      values (v.company_id, v.site_id, v.guard_id, 'verification', md5(v.id::text || '|fuera')::uuid, 'red',
              'Inicio de turno fuera del perímetro',
              coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda') || ' inició turno con selfie y sin GPS; su primera ubicación (' || v_hm
              || ') quedó a ' || coalesce(round(b.distance_m)::text, '?') || ' m, fuera del perímetro.', v.photo_path)
      on conflict (source, source_id) do nothing;
      v_n := v_n + 1;
    -- El administrador apagó esa alerta en este sitio: que no haya ubicación es lo normal, no una falta.
    elsif now() - v_at >= interval '10 minutes' and not private.site_without_gps(v.site_id) then
      update public.shift_verifications set location_state = 'timeout' where id = v.id;
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Pasó a roja: pasaron 10 minutos sin ninguna ubicación del guarda.'
       where source = 'verification' and source_id = v.id and reviewed_at is null;
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, photo_path)
      values (v.company_id, v.site_id, v.guard_id, 'verification', md5(v.id::text || '|sinubicacion')::uuid, 'red',
              'Inicio de turno sin ubicación (10 min)',
              coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda') || ' inició turno con selfie y sin GPS, y en 10 minutos '
              || 'no mandó ninguna ubicación. No se sabe si está en el puesto.', v.photo_path)
      on conflict (source, source_id) do nothing;
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
end $function$
;


-- Cerrar "no ha iniciado su turno" cuando inicia. La llegada tiene ahora la hora real: si fue sin internet, el aviso de ESE turno nació
-- después de ella y también termina.
CREATE OR REPLACE FUNCTION private.late_start_close(p_guard uuid, p_site uuid, p_at timestamp with time zone)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  v_n int := 0;
  v_shift uuid := private.shift_for(p_guard, p_site, p_at);
  v_late uuid := md5(v_shift::text || '|late')::uuid;   -- los avisos de private.start_tick para ese turno
  v_late30 uuid := md5(v_shift::text || '|30')::uuid;
  v_note text := 'El guarda inició turno a las ' || private.hora((select s.company_id from public.sites s where s.id = p_site), p_at);
begin
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_note || '. Su puesto sigue sin nadie que lo haya recibido.'
    from public.alerts a
   where a.source = 'late_start' and a.guard_id = p_guard and a.site_id = p_site
     and a.resolved_at is null and a.case_state <> 'closed' and a.created_at > p_at - interval '24 hours' and (a.created_at <= p_at or a.source_id in (v_late, v_late30))
     and a.post_id is not null and private.case_post_empty(a) and not exists (select 1 from private.post_guards(a.post_id) g where g.counts)
     and not exists (select 1 from public.alert_messages m where m.alert_id = a.id and m.body like 'El guarda inició turno a las %');
  for r in
    update public.alerts a
       set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema', resolved_note = v_note
     where a.source = 'late_start' and a.guard_id = p_guard and a.site_id = p_site
       and a.resolved_at is null and a.created_at > p_at - interval '24 hours' and (a.created_at <= p_at or a.source_id in (v_late, v_late30))
       and not (a.post_id is not null and private.case_post_empty(a) and not exists (select 1 from private.post_guards(a.post_id) g where g.counts))
    returning a.id, a.company_id, a.site_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, null, 'Sistema', 'system', 'resolved', 'Caso resuelto · ' || v_note);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$
;


drop function private.cover_arrive_do(uuid, uuid, uuid, real, boolean, boolean);


-- Llegó a cubrir (única dueña). p_at = la hora del escaneo si se envió después; la presencia cuenta desde ahora: el teléfono acaba de hablar.
CREATE OR REPLACE FUNCTION private.cover_arrive_do(p_user uuid, p_shift uuid, p_event uuid, p_dist real, p_auto boolean, p_by_phone boolean, p_at timestamptz DEFAULT now(), p_entry text DEFAULT NULL)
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
  -- Cómo se marcó, cuando no hay una ubicación que lo pruebe.
  v_how text := case p_entry when 'qr' then 'con el QR de la entrada' when 'no_qr' then 'sin leer el QR de la entrada' else 'con el botón, sin GPS' end;
  r record;
begin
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
  perform private.cover_notify(v_id, v_site.company_id, 'arrive',
    '✅ ' || coalesce(v_name, 'Quien cubría') || ' ya está en ' || v_site.name,
    'Llegó al sitio a las ' || v_hm || coalesce(' (a ' || round(p_dist) || ' m del punto)', ' (' || v_how || ')') || '. El puesto está cubierto.',
    v_site.id, p_shift, p_user);
  return true;
end $function$
;


CREATE OR REPLACE FUNCTION private.cover_arrived_alerts()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  sh public.shifts%rowtype;
  v_hm text := private.hora(new.company_id, coalesce(new.happened_at, now()));
  v_absent uuid;
  v_aname text;
  v_open uuid[];
  u uuid;
begin
  select * into sh from public.shifts where id = new.shift_id;
  -- Un turno de cobertura creado al vuelo no tiene guarda ausente que juzgar.
  v_absent := case when sh.id is not null and coalesce(sh.notes, '') not like 'Cobertura:%'
                        and sh.guard_id is distinct from new.actor_id then sh.guard_id end;
  select full_name into v_aname from public.profiles where id = v_absent;
  v_open := array(select a.id from public.alerts a
                   where a.cover_event = new.ref_id and a.cover_state in ('en_camino', 'tarde')
                     and a.resolved_at is null and a.case_state = 'open');
  for r in
    update public.alerts a
       set cover_state = 'cubierto', severity = 'yellow', case_state = 'escalated',
           escalated_at = coalesce(a.escalated_at, now()), escalated_name = coalesce(a.escalated_name, 'Sistema'),
           escalated_auto = coalesce(a.escalated_auto, true),
           guard_id = coalesce(v_absent, a.guard_id),
           suggested_fault = case when v_absent is not null then 'absent' else a.suggested_fault end,
           review_pending = case when v_absent is not null then true else a.review_pending end
     where a.cover_event = new.ref_id and a.cover_state in ('en_camino', 'tarde') and a.resolved_at is null
       and a.case_state <> 'closed'
    returning a.id, a.company_id, a.site_id, a.post_id, a.title, a.cover_name, a.guard_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'timeline',
            'Cubierto: ' || coalesce(r.cover_name, 'quien cubría') || ' llegó al sitio a las ' || v_hm
            || case when new.via = 'qr' then ' (escaneó el QR de la entrada)' when new.via = 'manual' then ' (lo marcó en la app, sin GPS)' else ' (GPS dentro del sitio)' end || '. La emergencia está resuelta.');
    if r.id = any(v_open) then
      insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
      values (r.company_id, r.id, r.site_id, r.guard_id, 'auto_escalated', 'Sistema', 'system',
              'Puesto cubierto: pasó al administrador para decidir.');
    end if;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'escalated',
            'Puesto cubierto, por decidir' || case when v_aname is not null
              then ': falta decidir si la ausencia de ' || v_aname || ' fue falta o justificada.'
              else '. El administrador cierra el caso con su resultado.' end);
    insert into public.site_log (id, company_id, site_id, post_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), r.company_id, r.site_id, r.post_id, 'Sistema', 'Sistema', 'respuesta',
            left(r.title || ' · Cubierto: ' || coalesce(r.cover_name, '?') || ' llegó a las ' || v_hm, 2000), now());
    -- Solo el administrador debe decidir: aviso a su teléfono. Monitoreo ve el cambio en pantalla.
    for u in select p.id from public.profiles p
              where p.company_id = r.company_id and p.active and p.role::text = 'company_admin' loop
      perform private.push_enqueue(u, r.company_id, 'alert', left('📋 Puesto cubierto, falta por decidir', 120),
        r.title || ' · ' || coalesce(v_aname, 'el guarda') || ': decida si fue falta o justificada.',
        'cover_decide:' || r.id::text || ':' || u::text,
        jsonb_build_object('site_id', r.site_id, 'alert_id', r.id), interval '12 hours');
    end loop;
  end loop;
  -- Lo que ese puesto tenía abierto sin estar ligado a esta cobertura (la roja nació después del aviso) también termina.
  perform private.cover_fills_post(new.ref_id);
  return null;
exception when others then
  raise warning 'cover_arrived_alerts: %', sqlerrm;
  return null;
end $function$
;


CREATE OR REPLACE FUNCTION private.shift_facts(p_shift uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'shift_id', sh.id, 'site_id', sh.site_id, 'guard_id', sh.guard_id,
    'scheduled', sh.starts_at, 'ends_at', sh.ends_at, 'grace', sh.grace_minutes,
    'arrived_at', att.t, 'via', arr.via, 'arrival_reason', arr.reason, 'arrival_by', arr.actor_name,
    'phone_at', arr.phone_at, 'server_at', arr.created_at,
    'clock_flag', clk.id is not null, 'clock_reviewed', rv.id is not null, 'clock_decision', rv.decision,
    'clock_note', clk.reason,
    'double_of', dbl.prev_shift, 'stayed', coalesce(dbl.stayed, false),
    'late_min', case when coalesce(dbl.stayed, false) then 0 when att.t is not null
                     then greatest(0, floor(extract(epoch from (att.t - sh.starts_at)) / 60)::int - sh.grace_minutes) end,
    'seen_by', coalesce(seen.actor_name, cl.actor_name),
    'seen_at', coalesce(seen.happened_at, cl.happened_at),
    'closed_outcome', cl.outcome, 'closed_by', cl.actor_name, 'closed_at', cl.happened_at,
    'delivered_at', dl.happened_at,
    'covered_by', cov.covered_by, 'covered_by_name', cov.covered_by_name, 'covered_from', cov.cover_from,
    'cover_kind', cov.cover_kind, 'cover_note', cov.reason, 'cover_marked_by', cov.actor_name,
    'cover_event', cov.id, 'cover_at', cov.happened_at, 'cover_arrived_at', cva.happened_at,
    'cover_arrival_note', cva.reason, 'cover_no_gps', coalesce(cva.via in ('manual', 'qr'), false), 'cover_needs_arrival', coalesce(cov.needs_arrival, false))
  from public.shifts sh
  left join lateral (
    select e.* from public.shift_events e
     where e.event = 'arrival'
       and (e.shift_id = sh.id or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
                                   and e.happened_at between private.arrival_from(sh.starts_at) and sh.ends_at))
     order by case e.via when 'app' then 1 when 'handover' then 2 else 3 end, e.happened_at
     limit 1) arr on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'clock_flag' and e.ref_id = arr.id
     order by e.happened_at limit 1) clk on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'clock_review' and e.ref_id = arr.id
     order by e.happened_at desc limit 1) rv on true
  -- La hora que vale: la del teléfono, salvo que quien revisó haya elegido la del servidor.
  left join lateral (
    select case when rv.decision = 'adjust' then arr.created_at else arr.happened_at end as t) att on true
  left join lateral private.shift_double(sh.id, att.t) dbl on att.t is not null
  left join lateral (
    select e.* from public.shift_events e where e.event = 'late_seen' and e.shift_id = sh.id
     order by e.happened_at limit 1) seen on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'absence_closed' and e.shift_id = sh.id
     order by e.happened_at desc limit 1) cl on true
  left join lateral (
    select e.* from (select x.* from public.shift_events x where x.event in ('covered', 'cover_ended') and x.shift_id = sh.id order by x.happened_at desc limit 1) e where e.event = 'covered') cov on true
  left join lateral (
    select e.* from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = cov.id
     order by e.happened_at limit 1) cva on true
  left join lateral (
    select e.* from public.shift_events e
     where e.event = 'delivered'
       and (e.shift_id = sh.id or (e.shift_id is null and e.guard_id = sh.guard_id and e.site_id = sh.site_id
                                   and e.happened_at between private.arrival_from(sh.starts_at) and sh.ends_at + interval '4 hours'))
       and (arr.happened_at is null or e.happened_at >= arr.happened_at)
     order by e.happened_at desc limit 1) dl on true
  where sh.id = p_shift
$function$
;


-- Escaneó sin internet y, antes de que entrara su aviso, mandaron a otro. ¿Ya estaba ahí? Entonces sigue cubriendo (R17: cuenta desde que
-- llega, y que otro diga "voy" no lo saca; R18: vale la hora del escaneo). Devuelve su cobertura, o null si no cuenta: llegó después de que
-- mandaran al otro, el otro ya llegó, un guarda recibió el puesto, cancelaron antes de que llegara, o ella ya había llegado a cubrir otro puesto.
create or replace function private.cover_was_first(p_user uuid, p_shift uuid, p_at timestamptz)
returns uuid language sql stable security definer set search_path to '' as $$
  select m.id
    from (select e.id, e.happened_at from public.shift_events e
           where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = p_user order by e.happened_at desc limit 1) m
    join public.shifts sh on sh.id = p_shift
   where p_at < (select min(n.happened_at) from public.shift_events n where n.event = 'covered' and n.shift_id = p_shift and n.happened_at > m.happened_at)
     and not exists (select 1 from public.shift_events n join public.shift_events x on x.ref_id = n.id and x.event in ('cover_arrived', 'cover_ended')
                      where n.event = 'covered' and n.shift_id = p_shift and n.happened_at >= m.happened_at)
     and not exists (select 1 from public.post_handovers h where h.post_id = private.shift_post(p_shift) and h.kind = 'reception' and h.created_at >= p_at)
     and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.actor_id = p_user and a.shift_id <> p_shift and a.happened_at > p_at)
     and (not sh.cancelled or exists (select 1 from private.shift_cancellations c where c.shift_id = p_shift and p_at <= c.cancelled_at))
$$;

-- Vuelve a quedar como quien cubre: termina la cobertura de quien iba en camino, las alertas pasan a su nombre y se le avisa al otro.
-- Devuelve la cobertura nueva; la llegada la marca después private.cover_arrive_do, como siempre.
create or replace function private.cover_keep(p_mine uuid, p_other uuid, p_at timestamptz)
returns uuid language plpgsql security definer set search_path to '' as $$
declare
  m public.shift_events%rowtype;
  o public.shift_events%rowtype;
  v_site text;
  v_text text;
  v_id uuid;
  u uuid;
begin
  select * into m from public.shift_events where id = p_mine;
  select * into o from public.shift_events where id = p_other;
  select name into v_site from public.sites where id = m.site_id;
  v_text := coalesce(m.covered_by_name, 'Quien cubría') || ' ya estaba en el puesto desde las ' || private.hora(m.company_id, p_at)
            || ' (su aviso entró tarde por falta de señal): ' || coalesce(o.covered_by_name, 'quien iba en camino') || ' ya no tiene que ir.';
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name, actor_role, reason, ref_id, source_id)
  values (o.company_id, o.site_id, o.shift_id, o.guard_id, 'cover_ended', 'app', clock_timestamp(), m.covered_by, m.covered_by_name, m.cover_kind, left(v_text, 500), o.id, o.id);
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name, actor_role, reason,
                                   covered_by, covered_by_name, cover_from, cover_kind)
  values (m.company_id, m.site_id, m.shift_id, m.guard_id, 'covered', 'app', clock_timestamp(), m.covered_by, m.covered_by_name, m.cover_kind, left(v_text, 500),
          m.covered_by, m.covered_by_name, m.cover_from, m.cover_kind)
  returning id into v_id;
  with mine as (
    update public.alerts a set cover_event = v_id, cover_by = m.covered_by, cover_name = m.covered_by_name
     where a.cover_event = o.id and a.case_state <> 'closed' returning a.id, a.company_id, a.site_id)
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select k.company_id, k.id, k.site_id, 'Sistema', 'system', 'timeline', v_text from mine k;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (m.company_id, m.covered_by, 'shift_cover_ended', o.covered_by, v_site || ' · ' || v_text);
  -- A quien iba en camino y, si lo mandó otra persona, también a ella.
  for u in select distinct q from unnest(array[o.covered_by, o.actor_id]) q where q is not null and q <> m.covered_by loop
    perform private.push_enqueue(u, o.company_id, 'alert', '✅ ' || coalesce(m.covered_by_name, 'Quien cubría') || ' ya está en ' || v_site, v_text,
      'cover_kept:' || o.id::text || ':' || u::text, jsonb_build_object('site_id', o.site_id, 'shift_id', o.shift_id), interval '12 hours');
  end loop;
  return v_id;
end $$;


drop function public.shift_cover_arrive(uuid, double precision, double precision, real, boolean, text);

CREATE OR REPLACE FUNCTION public.shift_cover_arrive(p_shift uuid, p_lat double precision, p_lng double precision, p_accuracy_m real DEFAULT NULL::real, p_is_mocked boolean DEFAULT NULL::boolean, p_ticket text DEFAULT NULL::text, p_entry jsonb DEFAULT NULL::jsonb, p_clock jsonb DEFAULT NULL::jsonb)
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
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select e.* into cov from public.shift_events e
   where e.event = 'covered' and e.shift_id = p_shift order by e.happened_at desc limit 1;
  -- El mismo envío otra vez (se cortó la señal antes de la respuesta): ya está anotado, solo falta su foto.
  if exists (select 1 from private.site_entry_scans x where x.id = v_eid and x.user_id = v_uid) then
    return jsonb_build_object('ok', true, 'already', true, 'photo_path', (select x.photo_path from private.site_entry_scans x where x.id = v_eid));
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
      raise exception 'Usted no está cubriendo este turno.' using errcode = '42501';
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
      raise exception 'La administración canceló este turno: ya no hay que cubrirlo.' using errcode = '22023';
    end if;
    -- Ya había llegado cuando lo cancelaron: sigue contando (R17). Sin la llave del teléfono nadie sabría si se va: solo se anota.
    if not v_app or not exists (select 1 from private.shift_cancellations c where c.shift_id = p_shift and v_at <= c.cancelled_at) then v_late := 'el turno ya estaba cancelado'; end if;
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
      'message', 'Su llegada de las ' || private.hora(v_site.company_id, v_at) || ' quedó registrada para la administración, pero ' || v_late || ': usted no está cubriendo el puesto.');
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_radius := coalesce(v_site.radius_m, 100);
  v_dist := private.photo_distance(p_lat, p_lng, v_site.lat, v_site.lng);

  -- Mandó una llave que ya no vale (venció o es de otra vez): si se aceptara, nadie notaría que el teléfono calló.
  if p_ticket is not null and not v_app then
    return jsonb_build_object('ok', false, 'need_key', true,
      'message', 'La llegada no se marcó: no se pudo comprobar este teléfono. Revise su conexión y toque otra vez.');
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
end $function$
;


revoke all on function private.site_uses_entry_qr(uuid), private.site_fix_inside(uuid, real, real, boolean), private.entry_at(timestamptz, jsonb, timestamptz), private.shift_cancelled_note(),
  private.cover_was_first(uuid, uuid, timestamptz), private.cover_keep(uuid, uuid, timestamptz),
  private.entry_last(uuid, jsonb, timestamptz, timestamptz), private.entry_scans_json(uuid, uuid), private.entry_alert(public.alerts),
  private.entry_mode(uuid, jsonb, timestamptz), private.entry_place_text(real, timestamptz, timestamptz),
  private.entry_scan_add(uuid, uuid, uuid, uuid, text, text, timestamptz, text, jsonb, timestamptz, boolean, text),
  private.entry_alert_open(public.sites, public.profiles, uuid, text, text, text),
  private.register_verification_do(uuid, uuid, text, text, real, uuid, double precision, double precision, text, text, text, uuid, timestamptz, boolean),
  private.cover_arrive_do(uuid, uuid, uuid, real, boolean, boolean, timestamptz, text) from public, anon, authenticated;
revoke all on function public.site_entry_qr(uuid), public.site_entry_qr_new(uuid), public.my_entry_qr(), public.shift_entry_scans(uuid), public.site_entry_scans(uuid),
  public.shift_cover_arrive(uuid, double precision, double precision, real, boolean, text, jsonb, jsonb),
  public.record_verification(uuid, uuid, uuid, text, text, real, uuid, double precision, double precision, text, text, timestamptz, uuid, real, jsonb, jsonb) from public, anon;
grant execute on function public.site_entry_qr(uuid), public.site_entry_qr_new(uuid), public.my_entry_qr(), public.shift_entry_scans(uuid), public.site_entry_scans(uuid),
  public.shift_cover_arrive(uuid, double precision, double precision, real, boolean, text, jsonb, jsonb),
  public.record_verification(uuid, uuid, uuid, text, text, real, uuid, double precision, double precision, text, text, timestamptz, uuid, real, jsonb, jsonb) to authenticated;
