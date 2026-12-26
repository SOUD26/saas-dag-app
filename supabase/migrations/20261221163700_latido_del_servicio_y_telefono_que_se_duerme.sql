-- PR 5 del plan de arreglos: el latido no muere.
-- Causa (teléfono): el latido lo mandaba la pantalla de la app con la sesión del guarda. Si el teléfono dormía o
-- cerraba la app, no había quién lo mandara ni quién renovara la sesión. Ahora lo manda el servicio de turno del
-- teléfono, que no tiene sesión: entra con la llave del teléfono (la misma del pánico sin sesión).
-- En la base:
--   1. Una sola regla para guardar un latido (private.guard_beat_store); la usan el camino con sesión (guard_beat,
--      misma firma: los APK viejos y la web siguen igual) y el camino con llave (guard_beat_ticket).
--   2. El latido trae la versión de la app y, si el servicio revivió, desde cuándo estuvo dormido.
--   3. "Sin señales · teléfono" (la app del teléfono se cerró sola): aviso naranja al supervisor con el paso exacto (private.phone_sleep_check).
--   4. La lista de "teléfono preparado" viaja con el pedido de registro y con cada latido; un teléfono que dice
--      que le falta algo no se puede aprobar (disparador en company_phones: vale para todos los caminos).

alter table public.guard_beats
  add column if not exists slept_s int,
  add column if not exists app_build text,
  add column if not exists phone_model text,
  add column if not exists android text;
alter table public.guard_presence
  add column if not exists app_build text,
  add column if not exists phone_model text,
  add column if not exists android text,
  add column if not exists phone_key uuid;
alter table public.company_phones
  add column if not exists ready jsonb,
  add column if not exists ready_at timestamptz;

comment on column public.guard_beats.slept_s is
  'Segundos que el servicio del teléfono estuvo sin correr antes de este latido (el sistema cerró la app). Null = no se cerró.';
comment on column public.guard_beats.phone_model is
  'Marca y modelo del teléfono que mandó el latido (p. ej. "Xiaomi 23021RAA2Y"). Telemetría del aparato, no de la persona: sirve para medir intervalos y cierres de la app por modelo.';
comment on column public.guard_beats.android is
  'Versión de Android del teléfono que mandó el latido (p. ej. "13").';
comment on column public.company_phones.ready is
  'Lista de preparación que reportó el teléfono (mismas llaves que guard_beats.perms). Null = app anterior, no lo dice.';

-- ---------- Qué le falta al teléfono: UNA regla (tablero del sitio, lista de teléfonos, pedido y aprobación) ----------
-- Solo cuenta lo que el teléfono dice expresamente que falta: una llave ausente (app anterior, o un teléfono que
-- no tiene ese ajuste) no es una falta.
create or replace function private.guard_perms_missing(p jsonb)
returns text[]
language sql immutable set search_path = ''
as $$
  select coalesce(array_remove(array[
    case when coalesce(p ->> 'location', 'ok') <> 'ok' or coalesce((p ->> 'gps_on')::boolean, true) = false then 'ubicación' end,
    case when coalesce((p ->> 'notifications')::boolean, true) = false then 'avisos' end,
    case when coalesce((p ->> 'battery_ok')::boolean, true) = false then 'batería sin límite' end,
    case when coalesce((p ->> 'bg_location')::boolean, true) = false then 'ubicación todo el tiempo' end,
    case when coalesce((p ->> 'autostart')::boolean, true) = false then 'inicio automático' end,
    case when coalesce((p ->> 'miui')::boolean, true) = false then 'otros permisos (Xiaomi)' end,
    case when coalesce((p ->> 'full_screen')::boolean, true) = false
           or coalesce((p ->> 'overlay')::boolean, true) = false then 'pantalla de alarma' end
  ], null), '{}'::text[])
$$;
revoke all on function private.guard_perms_missing(jsonb) from public, anon, authenticated;

-- Solo se guarda un objeto pequeño (lo manda el teléfono).
create or replace function private.perms_clean(p jsonb)
returns jsonb
language sql immutable set search_path = ''
as $$
  select case when jsonb_typeof(coalesce(p, '{}'::jsonb)) = 'object' and length(coalesce(p, '{}'::jsonb)::text) <= 600
              then coalesce(p, '{}'::jsonb) else '{}'::jsonb end
$$;
revoke all on function private.perms_clean(jsonb) from public, anon, authenticated;

-- ---------- La app del teléfono se cerró sola ----------
-- El texto nunca dice "se durmió" (Isaac, 2026-12-21): se leería como que el guarda se durmió. Es el teléfono.
-- Desde cuánto se avisa: lo mismo que "Sin señales" como mínimo (dos latidos perdidos).
create or replace function private.phone_sleep_min_s() returns int
language sql immutable set search_path = '' as $$ select 360 $$;
revoke all on function private.phone_sleep_min_s() from public, anon, authenticated;

-- El servicio revivió y dice cuánto estuvo sin funcionar (el teléfono no se apagó: eso lo descarta el teléfono).
-- Se avisa si fue largo (6 min o más) o si ya van 3 veces en una hora. Un aviso ABIERTO por guarda, sitio y día:
-- las siguientes veces se agregan a ese; si ya lo revisaron o cerraron y vuelve a pasar, se abre otro.
-- El texto es NEUTRO: dice lo que se sabe (la app dejó de funcionar, de cuándo a cuándo) y la causa más común. No
-- culpa al guarda ni lo disculpa: el servidor no puede saber si alguien forzó el cierre de la app.
create or replace function private.phone_sleep_check(
  p_guard uuid, p_company uuid, p_site uuid, p_at timestamptz, p_slept int, p_battery int, p_perms jsonb)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_tz text := private.photo_tz();
  v_n int;
  v_name text;
  v_sname text;
  v_line text;
  v_miss text[];
  v_key uuid;
  v_k int := 0;
begin
  if p_slept is null or p_slept <= 0 then return; end if;
  select count(*) into v_n from public.guard_beats b
   where b.guard_id = p_guard and b.site_id = p_site and b.slept_s is not null
     and b.happened_at > p_at - interval '60 minutes' and b.happened_at <= p_at;
  if p_slept < private.phone_sleep_min_s() and v_n < 3 then return; end if;

  select p.full_name into v_name from public.profiles p where p.id = p_guard;
  select s.name into v_sname from public.sites s where s.id = p_site;
  v_miss := private.guard_perms_missing(p_perms);
  v_line := 'Sin funcionar de ' || private.hora(p_company, p_at - make_interval(secs => p_slept))
            || ' a ' || private.hora(p_company, p_at)
            || ' (' || private.elapsed_text(make_interval(secs => p_slept)) || ')'
            || case when p_battery is not null then ', batería ' || p_battery || ' %' else '' end || '.';

  -- El aviso del día que sigue abierto; si los anteriores ya se atendieron, uno nuevo (llave con número de vuelta).
  loop
    v_key := md5('telefono_duerme|' || p_guard::text || '|' || p_site::text || '|'
                 || to_char(p_at at time zone v_tz, 'YYYYMMDD') || case when v_k > 0 then '|' || v_k else '' end)::uuid;
    exit when v_k >= 20 or not exists (
      select 1 from public.alerts a where a.source = 'other' and a.source_id = v_key
         and (a.reviewed_at is not null or a.resolved_at is not null or a.case_state = 'closed'));
    v_k := v_k + 1;
  end loop;

  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
  values (p_company, p_site, p_guard, 'other', v_key,
          'orange', 'Sin señales · teléfono',
          'La app SaaS-DAG dejó de funcionar en el teléfono de ' || coalesce(v_sname, 'el sitio')
          || ' (' || coalesce(v_name, 'guarda') || ') con el turno abierto. '
          || 'Lo más común es que el teléfono la cierre para ahorrar batería. '
          || case when cardinality(v_miss) > 0 then 'Le falta: ' || array_to_string(v_miss, ', ') || '. ' else '' end
          || 'Revise ese teléfono: 1) Abra SaaS-DAG y complete "Preparar este teléfono" si lo pide. '
          || '2) Ajustes > Aplicaciones > SaaS-DAG: "Inicio automático" encendido y batería "Sin restricciones". '
          || '3) En las apps recientes, mantenga presionada SaaS-DAG y toque el candado. '
          || '4) Xiaomi, Redmi o Poco: Ajustes > Batería > engranaje > "Limpiar la caché cuando el dispositivo esté bloqueado" en "Nunca".'
          || chr(10) || v_line)
  on conflict (source, source_id) do update
     set detail = left(public.alerts.detail || chr(10) || v_line, 4000)
   where public.alerts.reviewed_at is null and public.alerts.resolved_at is null and public.alerts.case_state <> 'closed'
     and position(v_line in public.alerts.detail) = 0;
end $$;
revoke all on function private.phone_sleep_check(uuid, uuid, uuid, timestamptz, int, int, jsonb) from public, anon, authenticated;

-- ---------- Guardar un latido: la única regla ----------
create or replace function private.guard_beat_store(
  p_uid uuid, p_id uuid, p_at timestamptz,
  p_lat double precision, p_lng double precision, p_accuracy_m real,
  p_battery int, p_charging boolean, p_perms jsonb, p_is_mocked boolean, p_phone_key uuid,
  p_app_build text, p_slept_from timestamptz, p_phone_model text, p_android text)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_company uuid;
  v_site uuid;
  v_at timestamptz;
  v_s public.sites%rowtype;
  v_dist real;
  v_inside boolean;
  v_nogps boolean;
  v_phone text := 'ok';
  v_perms jsonb := private.perms_clean(p_perms);
  v_build text := nullif(left(trim(coalesce(p_app_build, '')), 40), '');
  v_model text := nullif(left(trim(coalesce(p_phone_model, '')), 60), '');
  v_android text := nullif(left(trim(coalesce(p_android, '')), 20), '');
  v_slept int;
begin
  select company_id into v_company from public.profiles where id = p_uid and role::text = 'guard' and active;
  if v_company is null then return jsonb_build_object('ok', false, 'stored', false); end if;
  if p_id is null or p_at is null then return jsonb_build_object('ok', false, 'stored', false); end if;
  -- Un reloj adelantado no inventa un "visto" del futuro ni uno atrasado más de 2 h.
  v_at := least(private.device_time(p_at), now());

  if exists (select 1 from public.guard_beats where id = p_id) then
    return jsonb_build_object('ok', true, 'stored', false, 'already', true);
  end if;

  v_site := private.guard_turn_site(p_uid, v_at);
  if v_site is null then return jsonb_build_object('ok', true, 'stored', false, 'off_turn', true); end if;
  select * into v_s from public.sites where id = v_site;

  if p_lat is not null and p_lng is not null and p_lat between -90 and 90 and p_lng between -180 and 180 then
    v_dist := private.photo_distance(p_lat, p_lng, v_s.lat, v_s.lng);
    -- Con ubicación falsa o muy imprecisa no se afirma que estuvo dentro del perímetro.
    v_inside := case when coalesce(p_is_mocked, false) or coalesce(p_accuracy_m, 0) > 100 then null
                     else v_dist <= coalesce(v_s.radius_m, 100) end;
  end if;
  v_nogps := coalesce(v_perms ->> 'location', 'ok') <> 'ok' or coalesce((v_perms ->> 'gps_on')::boolean, true) = false;

  -- El puesto manda: el latido de un teléfono que no tiene el turno no cuenta como "el guarda está vivo".
  v_phone := private.duty_phone_check(p_uid, p_phone_key, v_inside);
  if v_phone = 'other_phone' then
    return jsonb_build_object('ok', true, 'stored', false, 'other_phone', true,
                              'since', (select x.duty_since from private.guard_duty_phone x where x.guard_id = p_uid));
  end if;

  -- "Estuve dormido desde": solo vale si es anterior a este latido y de las últimas 24 h.
  if p_slept_from is not null and p_slept_from < v_at and p_slept_from > v_at - interval '24 hours' then
    v_slept := extract(epoch from (v_at - p_slept_from))::int;
  end if;

  insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, inside_site, distance_m, battery_pct, charging, perms,
                                  accuracy_m, is_mocked, phone_key, slept_s, app_build, phone_model, android)
  values (p_id, p_uid, v_company, v_site, v_at, v_inside, v_dist, p_battery, p_charging, v_perms, p_accuracy_m, p_is_mocked, p_phone_key,
          v_slept, v_build, v_model, v_android);

  insert into public.guard_presence as gp (guard_id, company_id, site_id, happened_at, lat, lng, accuracy_m,
                                           inside_site, distance_m, battery_pct, charging, perms, no_gps_since, outside_since,
                                           app_build, phone_key, phone_model, android)
  values (p_uid, v_company, v_site, v_at, p_lat, p_lng, p_accuracy_m, v_inside, v_dist, p_battery, p_charging, v_perms,
          case when v_nogps then v_at end, case when v_inside is false then v_at end, v_build, p_phone_key, v_model, v_android)
  on conflict (guard_id) do update
     set company_id = excluded.company_id, site_id = excluded.site_id, happened_at = excluded.happened_at,
         last_beat_at = now(), lat = excluded.lat, lng = excluded.lng, accuracy_m = excluded.accuracy_m,
         inside_site = excluded.inside_site, distance_m = excluded.distance_m, battery_pct = excluded.battery_pct,
         charging = excluded.charging, perms = excluded.perms,
         app_build = coalesce(excluded.app_build, gp.app_build), phone_key = coalesce(excluded.phone_key, gp.phone_key),
         phone_model = coalesce(excluded.phone_model, gp.phone_model), android = coalesce(excluded.android, gp.android),
         no_gps_since = case when v_nogps then coalesce(case when gp.site_id = excluded.site_id then gp.no_gps_since end, excluded.happened_at) end,
         outside_since = case when v_inside is false then coalesce(case when gp.site_id = excluded.site_id then gp.outside_since end, excluded.happened_at)
                              when v_inside is true then null
                              else case when gp.site_id = excluded.site_id then gp.outside_since end end
   where gp.happened_at <= excluded.happened_at;

  -- La lista de teléfonos del administrador muestra cómo está preparado cada uno HOY, no solo el día del pedido.
  if p_phone_key is not null and v_perms <> '{}'::jsonb then
    update public.company_phones f set ready = v_perms, ready_at = now(), last_seen_at = now()
     where f.company_id = v_company and f.phone_key = p_phone_key;
  end if;

  perform private.location_flag(v_company, v_site, p_uid, 'guard', 'latido', p_accuracy_m, p_is_mocked, v_at);
  if v_slept is not null then
    perform private.phone_sleep_check(p_uid, v_company, v_site, v_at, v_slept, p_battery, v_perms);
  end if;
  -- 'missing': qué le falta al teléfono, para que la pantalla del guarda lo diga con las mismas palabras del tablero.
  -- 'on_post': ¿el guarda tiene un puesto recibido AHORA? (la misma regla del tablero, private.guard_duty_now). El
  -- servicio de turno del teléfono solo corre con un puesto recibido; si el puesto ya es de otro (relevo en otro
  -- teléfono, turno cerrado desde la web) y la app está cerrada, con esto se apaga solo: fuera del turno el
  -- teléfono no sigue leyendo ni mandando la ubicación. (El horario ±30 min sigue contando para guardar el latido.)
  return jsonb_build_object('ok', true, 'stored', true, 'taken_over', v_phone = 'taken_over',
                            'missing', to_jsonb(private.guard_perms_missing(v_perms)),
                            'on_post', private.guard_duty_now(p_uid) is not null);
end $$;
revoke all on function private.guard_beat_store(uuid, uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb, boolean, uuid, text, timestamptz, text, text)
  from public, anon, authenticated;

-- Camino con sesión (web y APK anteriores): misma firma de siempre.
create or replace function public.guard_beat(
  p_id uuid, p_at timestamptz,
  p_lat double precision default null, p_lng double precision default null, p_accuracy_m real default null,
  p_battery int default null, p_charging boolean default null, p_perms jsonb default '{}'::jsonb,
  p_is_mocked boolean default null, p_phone_key uuid default null)
returns jsonb
language sql volatile security definer set search_path = ''
as $$
  select private.guard_beat_store((select auth.uid()), p_id, p_at, p_lat, p_lng, p_accuracy_m, p_battery, p_charging,
                                  p_perms, p_is_mocked, p_phone_key, null, null, null, null)
$$;
revoke all on function public.guard_beat(uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb, boolean, uuid) from public, anon;
grant execute on function public.guard_beat(uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb, boolean, uuid) to authenticated;

-- Camino con llave (servicio de turno del APK): se llama sin sesión; la llave del teléfono es el permiso.
-- Es la misma llave del pánico sin sesión (private.panic_tickets): 30 días, se borra al desactivar la cuenta.
-- El latido cuenta para el teléfono donde nació la llave, diga lo que diga quien llama (p_phone_key no decide
-- nada: se conserva en la firma para no romper a quien ya lo manda). Una llave sin teléfono cuenta sin teléfono.
create or replace function public.guard_beat_ticket(
  p_ticket text, p_id uuid, p_at timestamptz,
  p_lat double precision default null, p_lng double precision default null, p_accuracy_m real default null,
  p_battery int default null, p_charging boolean default null, p_perms jsonb default '{}'::jsonb,
  p_is_mocked boolean default null, p_phone_key uuid default null,
  p_app_build text default null, p_slept_from timestamptz default null,
  p_phone_model text default null, p_android text default null)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  t private.panic_tickets%rowtype;
begin
  if coalesce(p_ticket, '') = '' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into t from private.panic_tickets
   where token_hash = encode(extensions.digest(p_ticket, 'sha256'), 'hex') and issued_at > now() - interval '30 days';
  if not found or not exists (
       select 1 from public.profiles p join public.companies c on c.id = p.company_id and c.active
        where p.id = t.guard_id and p.role = 'guard' and p.active) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.guard_beat_store(t.guard_id, p_id, p_at, p_lat, p_lng, p_accuracy_m, p_battery, p_charging,
                                  p_perms, p_is_mocked, t.phone_key, p_app_build, p_slept_from,
                                  p_phone_model, p_android);
end $$;
revoke all on function public.guard_beat_ticket(text, uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb, boolean, uuid, text, timestamptz, text, text) from public;
grant execute on function public.guard_beat_ticket(text, uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb, boolean, uuid, text, timestamptz, text, text) to anon, authenticated;

-- ---------- Teléfono preparado antes de aprobarlo ----------
-- El pedido lleva la lista. Si el teléfono dice que le falta algo, el pedido no sale: primero se prepara.
drop function if exists public.phone_request(uuid, text);
create function public.phone_request(p_phone_key uuid, p_label text default null, p_ready jsonb default null)
returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_co uuid;
  v_name text;
  v_status text;
  v_id uuid;
  v_at timestamptz;
  v_adm uuid;
  v_ready jsonb := case when p_ready is null then null else private.perms_clean(p_ready) end;
  v_miss text[] := private.guard_perms_missing(v_ready);
begin
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_phone_key is null then raise exception 'parámetros inválidos' using errcode = '22023'; end if;
  select p.company_id, p.full_name into v_co, v_name from public.profiles p where p.id = v_uid and p.active;
  if v_co is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  if cardinality(v_miss) > 0 then
    raise exception 'Falta preparar este teléfono: %', array_to_string(v_miss, ', ') using errcode = '22023';
  end if;
  insert into public.company_phones (company_id, phone_key, label, requested_by, last_seen_at, ready, ready_at)
  values (v_co, p_phone_key, left(coalesce(nullif(trim(p_label), ''), 'Teléfono de ' || coalesce(v_name, 'guarda')), 80), v_uid, now(),
          v_ready, case when v_ready is not null then now() end)
  on conflict (company_id, phone_key) do update
    set last_seen_at = now(),
        ready = coalesce(excluded.ready, public.company_phones.ready),
        ready_at = coalesce(excluded.ready_at, public.company_phones.ready_at),
        status = case when public.company_phones.status = 'revoked' then 'pending' else public.company_phones.status end,
        requested_by = case when public.company_phones.status = 'revoked' then v_uid else public.company_phones.requested_by end,
        requested_at = case when public.company_phones.status = 'revoked' then clock_timestamp() else public.company_phones.requested_at end
  returning status, id, requested_at into v_status, v_id, v_at;

  if v_status = 'pending' then
    begin
      for v_adm in
        select p.id from public.profiles p
         where p.company_id = v_co and p.role = 'company_admin' and p.active
      loop
        perform private.push_enqueue(
          v_adm, v_co, 'phone_request',
          'Un guarda pide registrar su teléfono',
          coalesce(v_name, 'Un guarda') || ' pide autorización para iniciar turno con este teléfono.',
          'phone_request:' || v_adm::text || ':' || v_id::text || ':' || extract(epoch from v_at)::text,
          '{}'::jsonb, interval '7 days');
      end loop;
    exception when others then null;
    end;
  end if;
  return v_status;
end $$;
revoke all on function public.phone_request(uuid, text, jsonb) from public, anon;
grant execute on function public.phone_request(uuid, text, jsonb) to authenticated;

-- Aprobar: por cualquier camino (lista de teléfonos, "para siempre" desde la alerta) pasa por aquí.
create or replace function private.phone_approve_ready() returns trigger
language plpgsql set search_path = '' as $$
declare
  v_miss text[] := private.guard_perms_missing(new.ready);
begin
  if cardinality(v_miss) > 0 then
    raise exception 'Este teléfono no está preparado. Le falta: %. Ábralo, complete "Preparar este teléfono" y vuelva a aprobar.',
      array_to_string(v_miss, ', ') using errcode = '22023';
  end if;
  return new;
end $$;
revoke all on function private.phone_approve_ready() from public, anon, authenticated;
drop trigger if exists trg_phone_approve_ready on public.company_phones;
create trigger trg_phone_approve_ready
  before insert or update of status on public.company_phones
  for each row when (new.status = 'approved')
  execute function private.phone_approve_ready();

-- La lista del administrador dice cómo está preparado cada teléfono.
drop function if exists public.phones_list(uuid);
create function public.phones_list(p_company uuid)
returns table (id uuid, label text, status text, requested_by_name text, requested_at timestamptz,
               decided_by_name text, decided_at timestamptz, last_seen_at timestamptz, required boolean,
               ready_known boolean, ready_missing text[], ready_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not coalesce(private.is_admin_of(p_company), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return query
    select f.id, f.label, f.status, rb.full_name, f.requested_at, db.full_name, f.decided_at, f.last_seen_at,
           (select c.phones_required from public.companies c where c.id = p_company),
           f.ready is not null, private.guard_perms_missing(f.ready), f.ready_at
      from public.company_phones f
      left join public.profiles rb on rb.id = f.requested_by
      left join public.profiles db on db.id = f.decided_by
     where f.company_id = p_company
     order by (f.status = 'pending') desc, f.requested_at desc
     limit 500;
end $$;
revoke all on function public.phones_list(uuid) from public, anon;
grant execute on function public.phones_list(uuid) to authenticated;

-- ---------- Ficha del guarda: versión de su app y estado de su teléfono ----------
-- La ven la administración de su empresa, el súper admin y el supervisor de un sitio del guarda.
create or replace function public.guard_app_info(p_guard uuid)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_co uuid;
begin
  select p.company_id into v_co from public.profiles p where p.id = p_guard and p.role = 'guard';
  if v_co is null or not coalesce(
       (select private.user_role()) = 'super_admin'
       or v_co = (select private.my_admin_company())
       or exists (select 1 from public.guard_sites gs
                   where gs.guard_id = p_guard and gs.active
                     and gs.site_id = any (((select private.my_supervised_sites()))::uuid[])), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return (
    select jsonb_build_object(
             'app_build', gp.app_build,
             'phone_model', gp.phone_model,
             'android', gp.android,
             'seen_at', gp.last_beat_at,
             'battery', gp.battery_pct,
             'missing', to_jsonb(private.guard_perms_missing(gp.perms)),
             'phone_label', (select f.label from public.company_phones f
                              where f.company_id = v_co and f.phone_key = gp.phone_key))
      from public.guard_presence gp where gp.guard_id = p_guard);
end $$;
revoke all on function public.guard_app_info(uuid) from public, anon;
grant execute on function public.guard_app_info(uuid) to authenticated;
