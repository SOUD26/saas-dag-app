-- El puesto manda: un guarda de turno trabaja desde UN teléfono (Isaac, 2026-12-18, "va"), con identidad estable
-- del teléfono (plan /planes/turno-telefono/auditoria-turno-telefono.md §5, PR 3).
--
-- Causa raíz: el servidor aceptaba latidos, inicios y recepciones de cualquier sesión del guarda, y la identidad del
-- teléfono era un UUID guardado en los datos de la app: si Xiaomi (app doble), "borrar datos" o una reinstalación
-- los borraba, el MISMO teléfono pasaba a ser "otro" (candado de teléfonos lo rechazaba y perdía su registro).
--
-- Identidad: la app ahora manda como phone_key un hash de ANDROID_ID (sobrevive a borrar datos y reinstalar; la app
-- doble es otro usuario de Android y tiene otra). Transición: phone_key_link(nueva, vieja) pasa a la llave nueva el
-- registro aprobado, el turno y la llave de pánico que tenía la vieja; nadie vuelve a registrar su teléfono.
--
-- Regla:
-- * De turno: el teléfono que tiene el puesto (el primero que reportó en ese turno) manda. Otro teléfono puede entrar,
--   pero el servidor no acepta sus latidos, ni que inicie turno ni que reciba un puesto; la app le muestra
--   "Está de turno en otro teléfono". Aviso amarillo al supervisor (una vez por teléfono y turno). El pánico funciona
--   en los dos (no pasa por aquí).
-- * Si el teléfono del puesto dejó de reportar (sin latidos en el tiempo de "Sin señales" del sitio, nunca menos de
--   6 min = 2 latidos) y el otro teléfono reporta DENTRO del sitio con GPS válido, el otro toma el turno. Aviso amarillo.
-- * Sin turno: gana el teléfono que entra; las demás sesiones del guarda se cierran (la app vieja vuelve a "Entrar").
-- * Recuperación: si el teléfono del puesto vuelve con sus datos borrados (misma identidad, cola vacía), sigue el turno
--   con la hora del servidor y el supervisor recibe aviso amarillo de que pudo perder registros sin enviar.
-- APK viejos (sin identidad de teléfono) siguen funcionando como antes.

alter table public.guard_beats add column if not exists phone_key uuid;

create table if not exists private.guard_duty_phone (
  guard_id uuid primary key references public.profiles(id) on delete cascade,
  phone_key uuid not null,
  duty_since timestamptz not null,       -- el turno (recepción) al que pertenece; otro turno = se vuelve a decidir
  since timestamptz not null default now() -- desde cuándo este teléfono tiene el puesto
);
revoke all on private.guard_duty_phone from public, anon, authenticated;

-- ¿Puede este teléfono trabajar el turno? 'ok' | 'other_phone' | 'taken_over'.
-- p_inside: el teléfono reporta dentro del sitio con GPS válido (solo los latidos lo saben; null = no se sabe).
create or replace function private.duty_phone_check(p_guard uuid, p_phone_key uuid, p_inside boolean)
returns text
language plpgsql volatile security definer set search_path = ''
as $$
declare
  d jsonb := private.guard_duty_now(p_guard);
  v_since timestamptz;
  v_site uuid;
  rec private.guard_duty_phone%rowtype;
  v_last timestamptz;
  v_win int;
  v_name text;
  v_sname text;
  v_co uuid;
begin
  if p_phone_key is null or d is null or coalesce((d ->> 'stale')::boolean, false) then
    return 'ok';
  end if;
  v_since := (d ->> 'since')::timestamptz;
  v_site := (d ->> 'site_id')::uuid;
  select * into rec from private.guard_duty_phone where guard_id = p_guard for update;
  if not found or rec.duty_since is distinct from v_since then
    insert into private.guard_duty_phone as x (guard_id, phone_key, duty_since, since)
    values (p_guard, p_phone_key, v_since, now())
    on conflict (guard_id) do update set phone_key = excluded.phone_key, duty_since = excluded.duty_since, since = now();
    return 'ok';
  end if;
  if rec.phone_key = p_phone_key then
    return 'ok';
  end if;

  select p.full_name, p.company_id into v_name, v_co from public.profiles p where p.id = p_guard;
  select s.name into v_sname from public.sites s where s.id = v_site;
  -- ¿El teléfono del puesto sigue vivo? Último latido suyo (o desde que tomó el puesto) dentro del tiempo de
  -- "Sin señales" del sitio, nunca menos de 6 min (2 latidos de 3 min).
  select greatest(coalesce(r.orange_s, 360), 360) into v_win from private.presence_rule('silent', v_site) r;
  v_last := greatest(rec.since, coalesce((select max(b.received_at) from public.guard_beats b
                                          where b.guard_id = p_guard and b.phone_key = rec.phone_key
                                            and b.received_at > now() - interval '1 day'), '-infinity'::timestamptz));
  if now() - v_last < make_interval(secs => coalesce(v_win, 360)) or p_inside is distinct from true then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (v_co, v_site, p_guard, 'other',
            md5('otro_telefono|' || p_guard::text || '|' || extract(epoch from v_since)::bigint::text || '|' || p_phone_key::text)::uuid,
            'yellow', 'Guarda en otro teléfono',
            coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda')
            || ' entró desde otro teléfono mientras está de turno. El turno sigue en el teléfono con el que lo trabaja'
            || ' (último reporte a las ' || to_char(v_last at time zone private.photo_tz(), 'HH24:MI')
            || '); el otro no puede trabajar el turno. Confirme con el guarda.')
    on conflict (source, source_id) do nothing;
    return 'other_phone';
  end if;

  -- El teléfono del puesto calló y este reporta dentro del sitio: sigue el turno aquí.
  update private.guard_duty_phone set phone_key = p_phone_key, since = now() where guard_id = p_guard;
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
  values (v_co, v_site, p_guard, 'other',
          md5('cambio_telefono|' || p_guard::text || '|' || extract(epoch from v_since)::bigint::text || '|' || p_phone_key::text)::uuid,
          'yellow', 'Guarda siguió el turno en otro teléfono',
          coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda')
          || ' siguió su turno en otro teléfono a las ' || to_char(now() at time zone private.photo_tz(), 'HH24:MI')
          || ', dentro del sitio. El anterior dejó de reportar a las '
          || to_char(v_last at time zone private.photo_tz(), 'HH24:MI') || '.')
  on conflict (source, source_id) do nothing;
  return 'taken_over';
end $$;
revoke all on function private.duty_phone_check(uuid, uuid, boolean) from public, anon, authenticated;

-- Para iniciar turno o recibir un puesto: si ya está de turno en otro teléfono vivo, no se puede desde este.
create or replace function private.duty_phone_guard(p_phone_key uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  rec private.guard_duty_phone%rowtype;
begin
  if private.user_role() <> 'guard' then return; end if;
  if private.duty_phone_check(v_uid, p_phone_key, null) = 'other_phone' then
    select * into rec from private.guard_duty_phone where guard_id = v_uid;
    raise exception 'Está de turno en otro teléfono desde las %. Entregue el puesto en ese teléfono o pida a su supervisor que lo pase.',
      to_char(rec.duty_since at time zone private.photo_tz(), 'HH24:MI') using errcode = '22023';
  end if;
end $$;
revoke all on function private.duty_phone_guard(uuid) from public, anon, authenticated;

-- Transición de identidad: la llave vieja (UUID guardado en la app) pasa a la llave estable (ANDROID_ID con hash).
-- Solo dentro de la empresa del guarda y solo si la llave nueva no tiene ya su propio registro. Idempotente.
create or replace function public.phone_key_link(p_new uuid, p_old uuid)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_co uuid;
  v_n int := 0;
begin
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select p.company_id into v_co from public.profiles p where p.id = v_uid and p.active;
  if v_co is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  if p_new is null or p_old is null or p_new = p_old then
    return jsonb_build_object('linked', 0);
  end if;
  update public.company_phones f set phone_key = p_new
   where f.company_id = v_co and f.phone_key = p_old
     and not exists (select 1 from public.company_phones g where g.company_id = v_co and g.phone_key = p_new);
  get diagnostics v_n = row_count;
  update private.guard_duty_phone set phone_key = p_new where guard_id = v_uid and phone_key = p_old;
  update private.panic_tickets set phone_key = p_new where guard_id = v_uid and phone_key = p_old;
  if v_n > 0 then
    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (v_co, v_uid, 'phone_key_linked', v_uid, 'Teléfono registrado pasa a identidad estable (' || p_old::text || ' -> ' || p_new::text || ')');
  end if;
  return jsonb_build_object('linked', v_n);
end $$;
revoke all on function public.phone_key_link(uuid, uuid) from public, anon;
grant execute on function public.phone_key_link(uuid, uuid) to authenticated;

-- Al abrir la app del guarda: ¿este teléfono puede trabajar? Sin turno, este teléfono gana y las demás sesiones
-- del guarda se cierran. p_fresh = la app llega sin sus datos (borrados o reinstalada): si es el teléfono del turno,
-- aviso amarillo de que pudo perder registros sin enviar.
drop function if exists public.guard_phone_claim(uuid);
create or replace function public.guard_phone_claim(p_phone_key uuid, p_fresh boolean default false)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_sid uuid := nullif((select auth.jwt()) ->> 'session_id', '')::uuid;
  d jsonb;
  v_state text;
  v_site uuid;
  v_name text;
  v_sname text;
  v_co uuid;
  rec private.guard_duty_phone%rowtype;
  v_was boolean;
begin
  if v_uid is null or private.user_role() is distinct from 'guard' or p_phone_key is null then
    return jsonb_build_object('state', 'ok');
  end if;
  d := private.guard_duty_now(v_uid);
  if d is null or coalesce((d ->> 'stale')::boolean, false) then
    delete from private.guard_duty_phone where guard_id = v_uid;
    if v_sid is not null then
      delete from auth.sessions where user_id = v_uid and id <> v_sid;  -- borra también sus refresh_tokens (cascada)
    end if;
    return jsonb_build_object('state', 'ok');
  end if;
  -- ¿Este teléfono ya era el del turno? Solo entonces "volver sin datos" es una pérdida posible (no la primera vez).
  v_was := exists (select 1 from private.guard_duty_phone x where x.guard_id = v_uid and x.phone_key = p_phone_key
                                                              and x.duty_since = (d ->> 'since')::timestamptz);
  v_state := private.duty_phone_check(v_uid, p_phone_key, null);
  select * into rec from private.guard_duty_phone where guard_id = v_uid;
  if v_state = 'ok' and v_was and coalesce(p_fresh, false) then
    v_site := (d ->> 'site_id')::uuid;
    select p.full_name, p.company_id into v_name, v_co from public.profiles p where p.id = v_uid;
    select s.name into v_sname from public.sites s where s.id = v_site;
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (v_co, v_site, v_uid, 'other',
            md5('telefono_reinicio|' || v_uid::text || '|' || extract(epoch from rec.duty_since)::bigint::text || '|'
                || to_char(now(), 'YYYYMMDDHH24MI'))::uuid,
            'yellow', 'Teléfono del guarda se reinició',
            coalesce(v_sname, 'Sitio') || ': el teléfono de ' || coalesce(v_name, 'el guarda')
            || ' volvió sin sus datos (borrados o app reinstalada) a las '
            || to_char(now() at time zone private.photo_tz(), 'HH24:MI')
            || '. El turno sigue desde las ' || to_char(rec.duty_since at time zone private.photo_tz(), 'HH24:MI')
            || ', pero pudo perder registros que no se habían enviado. Confirme con el guarda.')
    on conflict (source, source_id) do nothing;
  end if;
  return jsonb_build_object('state', v_state, 'since', rec.duty_since);
end $$;
revoke all on function public.guard_phone_claim(uuid, boolean) from public, anon;
grant execute on function public.guard_phone_claim(uuid, boolean) to authenticated;

-- Latido con la identidad del teléfono (parámetro nuevo AL FINAL con valor por defecto: los APK viejos siguen igual).
drop function if exists public.guard_beat(uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb, boolean);
create or replace function public.guard_beat(
  p_id uuid, p_at timestamptz,
  p_lat double precision default null, p_lng double precision default null, p_accuracy_m real default null,
  p_battery int default null, p_charging boolean default null, p_perms jsonb default '{}'::jsonb,
  p_is_mocked boolean default null, p_phone_key uuid default null)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_company uuid;
  v_site uuid;
  v_at timestamptz;
  v_s public.sites%rowtype;
  v_dist real;
  v_inside boolean;
  v_nogps boolean;
  v_phone text := 'ok';
  v_perms jsonb := case when jsonb_typeof(coalesce(p_perms, '{}'::jsonb)) = 'object' then coalesce(p_perms, '{}'::jsonb) else '{}'::jsonb end;
begin
  select company_id into v_company from public.profiles where id = v_uid and role::text = 'guard' and active;
  if v_company is null then return jsonb_build_object('ok', false, 'stored', false); end if;
  if p_id is null or p_at is null then return jsonb_build_object('ok', false, 'stored', false); end if;
  if length(v_perms::text) > 600 then v_perms := '{}'::jsonb; end if;
  -- Un reloj adelantado no inventa un "visto" del futuro ni uno atrasado más de 2 h.
  v_at := least(private.device_time(p_at), now());

  if exists (select 1 from public.guard_beats where id = p_id) then
    return jsonb_build_object('ok', true, 'stored', false, 'already', true);
  end if;

  v_site := private.guard_turn_site(v_uid, v_at);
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
  v_phone := private.duty_phone_check(v_uid, p_phone_key, v_inside);
  if v_phone = 'other_phone' then
    return jsonb_build_object('ok', true, 'stored', false, 'other_phone', true,
                              'since', (select x.duty_since from private.guard_duty_phone x where x.guard_id = v_uid));
  end if;

  insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, inside_site, distance_m, battery_pct, charging, perms,
                                  accuracy_m, is_mocked, phone_key)
  values (p_id, v_uid, v_company, v_site, v_at, v_inside, v_dist, p_battery, p_charging, v_perms, p_accuracy_m, p_is_mocked, p_phone_key);

  insert into public.guard_presence as gp (guard_id, company_id, site_id, happened_at, lat, lng, accuracy_m,
                                           inside_site, distance_m, battery_pct, charging, perms, no_gps_since, outside_since)
  values (v_uid, v_company, v_site, v_at, p_lat, p_lng, p_accuracy_m, v_inside, v_dist, p_battery, p_charging, v_perms,
          case when v_nogps then v_at end, case when v_inside is false then v_at end)
  on conflict (guard_id) do update
     set company_id = excluded.company_id, site_id = excluded.site_id, happened_at = excluded.happened_at,
         last_beat_at = now(), lat = excluded.lat, lng = excluded.lng, accuracy_m = excluded.accuracy_m,
         inside_site = excluded.inside_site, distance_m = excluded.distance_m, battery_pct = excluded.battery_pct,
         charging = excluded.charging, perms = excluded.perms,
         no_gps_since = case when v_nogps then coalesce(case when gp.site_id = excluded.site_id then gp.no_gps_since end, excluded.happened_at) end,
         outside_since = case when v_inside is false then coalesce(case when gp.site_id = excluded.site_id then gp.outside_since end, excluded.happened_at)
                              when v_inside is true then null
                              else case when gp.site_id = excluded.site_id then gp.outside_since end end
   where gp.happened_at <= excluded.happened_at;

  perform private.location_flag(v_company, v_site, v_uid, 'guard', 'latido', p_accuracy_m, p_is_mocked, v_at);
  return jsonb_build_object('ok', true, 'stored', true, 'taken_over', v_phone = 'taken_over');
end $$;
revoke all on function public.guard_beat(uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb, boolean, uuid) from public, anon;
grant execute on function public.guard_beat(uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb, boolean, uuid) to authenticated;

-- Iniciar turno y recibir puesto: el mismo candado (se inserta en las funciones vigentes, sin copiarlas enteras).
do $mig$
declare d text; m text;
begin
  d := pg_get_functiondef('public.record_verification(uuid, uuid, uuid, text, text, real, uuid, double precision, double precision, text, text, timestamptz, uuid, real)'::regprocedure);
  m := '  -- Candado de teléfonos. Estricto: SIEMPRE se valida (un registro atrasado ya no lo salta).';
  if position('private.duty_phone_guard' in d) = 0 then
    if position(m in d) = 0 then raise exception 'record_verification cambió: revisar a mano'; end if;
    d := replace(d, m, '  -- El puesto manda: ya de turno en otro teléfono vivo, desde este no se inicia otro turno.' || chr(10)
                       || '  if p_kind = ''shift_start'' then perform private.duty_phone_guard(p_phone_key); end if;' || chr(10) || m);
    execute d;
  end if;

  d := pg_get_functiondef('public.record_handover(uuid, uuid, text, jsonb, text, uuid, uuid, boolean, double precision, double precision, timestamptz, uuid)'::regprocedure);
  m := '  select * into rec from public.submit_handover(';
  if position('private.duty_phone_guard' in d) = 0 then
    if position(m in d) = 0 then raise exception 'record_handover cambió: revisar a mano'; end if;
    d := replace(d, m, '  -- El puesto manda: de turno en otro teléfono vivo, desde este no se recibe otro puesto.' || chr(10)
                       || '  if p_kind = ''reception'' then perform private.duty_phone_guard(p_phone_key); end if;' || chr(10) || m);
    -- Recibido el puesto, el teléfono que lo recibió queda como el del turno.
    m := '  return query select rec.r_id, rec.r_result, rec.r_severity, rec.r_detail;';
    if position(m in d) = 0 then raise exception 'record_handover cambió (final): revisar a mano'; end if;
    d := replace(d, m, '  if p_kind = ''reception'' and private.user_role() = ''guard'' then' || chr(10)
                       || '    perform private.duty_phone_check((select auth.uid()), p_phone_key, null);' || chr(10)
                       || '  end if;' || chr(10) || m);
    execute d;
  end if;
end $mig$;
