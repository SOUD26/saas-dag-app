-- El latido del guarda se guarda primero; lo demás corre después y no puede deshacerlo.
-- Diseño: docs/disenos/el-latido-se-guarda-primero.md.
-- barrera: quita líneas de private.guard_beat_store: lo que va después de guardar pasa a private.beat_settle
-- barrera: quita líneas de private.duty_phone_check: de qué teléfono es el turno lo contesta private.duty_phone_says

-- Se forma en la fila menos de un segundo (la base busca choques al segundo), suelta todo, deja pasar a los demás y vuelve a intentar.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  for i in 1..40 loop
    begin
      perform set_config('lock_timeout', '150ms', true);  -- cuenta por cada tabla, no en total
      lock table public.guard_beats, public.guard_presence in access exclusive mode;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then null;
    end;
    perform pg_sleep(1);
  end loop;
  raise exception 'Las tablas de los latidos siguieron ocupadas: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

-- Lo ya guardado nace terminado.
alter table public.guard_beats add column settled boolean not null default true;
comment on column public.guard_beats.settled is 'false = guardado, pero lo que va después no terminó. Lo termina private.beat_finish.';
create index guard_beats_pending on public.guard_beats (received_at) where not settled;

-- El corte a mano se mira cuando el latido se termina, no cuando se guarda.
drop trigger trg_hand_cut_after_close on public.guard_beats;
create trigger trg_hand_cut_after_close after insert or update of settled on public.guard_beats for each row
  when (new.settled and private.cut_by_hand(new.power ->> 'reason')) execute function private.hand_cut_after_close();

-- Las alertas de presencia ya no van dentro de la escritura del latido: las llama private.beat_settle.
drop trigger trg_presence_on_beat on public.guard_presence;
drop function private.presence_on_beat();

-- ¿El turno es de este teléfono? Solo contesta; no escribe ni avisa.
create function private.duty_phone_says(p_guard uuid, p_phone_key uuid, p_inside boolean) returns text
language plpgsql stable security definer set search_path = '' as $f$
-- 'mine': ya es el del turno, o no aplica. 'new': el turno no tiene teléfono anotado. 'other_phone': el turno es de otro.
-- 'taken_over': el del turno calló y este reporta dentro del sitio, así que el turno sigue en este.
declare
  d jsonb;
  x private.guard_duty_phone%rowtype;
  v_last timestamptz;
  v_win int;
begin
  if p_phone_key is null then return 'mine'; end if;
  d := private.guard_duty_now(p_guard);
  if d is null or coalesce((d ->> 'stale')::boolean, false) then return 'mine'; end if;
  select * into x from private.guard_duty_phone where guard_id = p_guard;
  if not found or x.duty_since is distinct from (d ->> 'since')::timestamptz then return 'new'; end if;
  if x.phone_key = p_phone_key then return 'mine'; end if;
  -- ¿El teléfono del puesto sigue vivo? Último latido suyo (o desde que tomó el puesto) dentro del tiempo de
  -- "Sin señales" del sitio, nunca menos de 6 min (2 latidos de 3 min).
  select greatest(coalesce(r.orange_s, 360), 360) into v_win from private.presence_rule('silent', (d ->> 'site_id')::uuid) r;
  v_last := greatest(x.since, coalesce((select max(b.received_at) from public.guard_beats b where b.guard_id = p_guard and b.phone_key = x.phone_key
                                          and b.received_at > now() - interval '1 day'), '-infinity'::timestamptz));
  if now() - v_last < make_interval(secs => coalesce(v_win, 360)) or p_inside is distinct from true then return 'other_phone'; end if;
  return 'taken_over';
end $f$;

CREATE OR REPLACE FUNCTION private.duty_phone_check(p_guard uuid, p_phone_key uuid, p_inside boolean)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  d jsonb := private.guard_duty_now(p_guard);
  v_since timestamptz;
  v_site uuid;
  rec private.guard_duty_phone%rowtype;
  v_last timestamptz;
  v_says text;
  v_name text;
  v_sname text;
  v_co uuid;
begin
  if p_phone_key is null or d is null or coalesce((d ->> 'stale')::boolean, false) then
    return 'ok';
  end if;
  v_since := (d ->> 'since')::timestamptz;
  v_site := (d ->> 'site_id')::uuid;
  -- La respuesta la da private.duty_phone_says, con la fila tomada; aquí solo se anota el turno o se avisa.
  select * into rec from private.guard_duty_phone where guard_id = p_guard for update;
  v_says := private.duty_phone_says(p_guard, p_phone_key, p_inside);
  if v_says = 'mine' then
    return 'ok';
  end if;
  if v_says = 'new' then
    insert into private.guard_duty_phone as x (guard_id, phone_key, duty_since, since)
    values (p_guard, p_phone_key, v_since, now())
    on conflict (guard_id) do update set phone_key = excluded.phone_key, duty_since = excluded.duty_since, since = now();
    return 'ok';
  end if;

  select p.full_name, p.company_id into v_name, v_co from public.profiles p where p.id = p_guard;
  select s.name into v_sname from public.sites s where s.id = v_site;
  -- Último reporte del teléfono del puesto (o desde que lo tomó), para decirlo en el aviso.
  v_last := greatest(rec.since, coalesce((select max(b.received_at) from public.guard_beats b
                                          where b.guard_id = p_guard and b.phone_key = rec.phone_key
                                            and b.received_at > now() - interval '1 day'), '-infinity'::timestamptz));
  if v_says = 'other_phone' then
    perform private.alert_open(
      p_kind => 'otro_telefono', p_company_id => v_co, p_site_id => v_site, p_guard_id => p_guard, p_source => 'other',
      p_source_id => md5('otro_telefono|' || p_guard::text || '|' || extract(epoch from v_since)::bigint::text || '|' || p_phone_key::text)::uuid,
      p_severity => 'yellow', p_title => 'Guarda en otro teléfono',
      p_detail => coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda')
            || ' entró desde otro teléfono mientras está de turno. El turno sigue en el teléfono con el que lo trabaja'
            || ' (último reporte a las ' || private.hora(v_co, v_last)
            || '); el otro no puede trabajar el turno. Confirme con el guarda.');
    return 'other_phone';
  end if;

  -- El teléfono del puesto calló y este reporta dentro del sitio: sigue el turno aquí.
  update private.guard_duty_phone set phone_key = p_phone_key, since = now() where guard_id = p_guard;
  perform private.alert_open(
    p_kind => 'siguio_en_otro_telefono', p_company_id => v_co, p_site_id => v_site, p_guard_id => p_guard, p_source => 'other',
    p_source_id => md5('cambio_telefono|' || p_guard::text || '|' || extract(epoch from v_since)::bigint::text || '|' || p_phone_key::text)::uuid,
    p_severity => 'yellow', p_title => 'Guarda siguió el turno en otro teléfono',
    p_detail => coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda')
          || ' siguió su turno en otro teléfono a las ' || private.hora(v_co, now())
          || ', dentro del sitio. El anterior dejó de reportar a las '
          || private.hora(v_co, v_last) || '.');
  return 'taken_over';
end $function$;

-- Lo que va después de guardar un latido. p_live: el latido acaba de entrar. Si no, lo termina el reloj y hace solo lo que es de
-- ese latido: la llegada, el teléfono del turno y la lista de teléfonos dependen de cómo está el guarda ahora, no entonces.
create function private.beat_settle(p_id uuid, p_live boolean) returns jsonb
language plpgsql security definer set search_path = '' as $f$
declare
  b public.guard_beats%rowtype;
  gp public.guard_presence%rowtype;
  v_phone text;
begin
  select * into b from public.guard_beats where id = p_id;
  if p_live then
    perform private.cover_arrive_lock(b.guard_id, null);
    -- De quién es el turno se decide aquí, con la fila tomada. Lo que se preguntó antes solo sirvió para no guardar un latido ajeno.
    perform 1 from private.guard_duty_phone where guard_id = b.guard_id for update;
    v_phone := private.duty_phone_says(b.guard_id, b.phone_key, b.inside_site);
    if v_phone <> 'mine' then
      v_phone := private.duty_phone_check(b.guard_id, b.phone_key, b.inside_site);
      if v_phone = 'other_phone' then
        return jsonb_build_object('ok', true, 'stored', false, 'other_phone', true,
                                  'since', (select x.duty_since from private.guard_duty_phone x where x.guard_id = b.guard_id));
      end if;
    end if;
    select * into gp from public.guard_presence where guard_id = b.guard_id and happened_at = b.happened_at;
    if found then  -- solo si sigue siendo el último: un latido atrasado no marca la llegada
      perform private.cover_auto_arrive(b.guard_id, b.happened_at, gp.lat, gp.lng, b.accuracy_m, b.is_mocked, false);
    end if;
  end if;
  update public.guard_beats set settled = true where id = b.id and not settled;
  if not found then return null; end if;
  if p_live then
    begin perform private.presence_check(b.guard_id);
    exception when others then perform private.server_error('presence_check', sqlerrm); end;
    if b.phone_key is not null and b.perms <> '{}'::jsonb then
      update public.company_phones f set ready = b.perms, ready_at = now(), last_seen_at = now()
       where f.company_id = b.company_id and f.phone_key = b.phone_key;
    end if;
  end if;
  perform private.location_flag(b.company_id, b.site_id, b.guard_id, 'guard', 'latido', b.accuracy_m, b.is_mocked, b.happened_at);
  if b.slept_s is not null then
    perform private.phone_sleep_check(b.guard_id, b.company_id, b.site_id, b.happened_at, b.slept_s, b.battery_pct, b.perms);
  end if;
  if not p_live then return null; end if;
  -- 'missing': qué le falta al teléfono, para que la pantalla del guarda lo diga con las mismas palabras del tablero.
  -- 'on_post': ¿el guarda tiene un puesto recibido AHORA? (la misma regla del tablero, private.guard_duty_now). El
  -- servicio de turno del teléfono solo corre con un puesto recibido; si el puesto ya es de otro (relevo en otro
  -- teléfono, turno cerrado desde la web) y la app está cerrada, con esto se apaga solo: fuera del turno el
  -- teléfono no sigue leyendo ni mandando la ubicación. (El horario ±30 min sigue contando para guardar el latido.)
  return jsonb_build_object('ok', true, 'stored', true, 'taken_over', v_phone = 'taken_over',
                            'missing', to_jsonb(private.guard_perms_missing(b.perms)),
                            'on_post', private.guard_duty_now(b.guard_id) is not null or exists (select 1 from private.cover_on_way(b.guard_id)));
end $f$;

CREATE OR REPLACE FUNCTION private.guard_beat_store(p_uid uuid, p_id uuid, p_at timestamp with time zone, p_lat double precision, p_lng double precision, p_accuracy_m real, p_battery integer, p_charging boolean, p_perms jsonb, p_is_mocked boolean, p_phone_key uuid, p_app_build text, p_slept_from timestamp with time zone, p_phone_model text, p_android text, p_power jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_company uuid;
  v_site uuid;
  v_at timestamptz;
  v_s public.sites%rowtype;
  v_dist real;
  v_inside boolean;
  v_nogps boolean;
  v_phone text;
  v_perms jsonb := private.perms_clean(p_perms);
  v_build text := nullif(left(trim(coalesce(p_app_build, '')), 40), '');
  v_model text := nullif(left(trim(coalesce(p_phone_model, '')), 60), '');
  v_android text := nullif(left(trim(coalesce(p_android, '')), 20), '');
  v_slept int;
  v_power jsonb;
  v_ans jsonb;
  v_prev public.guard_presence%rowtype;
begin
  select company_id into v_company from public.profiles where id = p_uid and role::text = 'guard' and active;
  if v_company is null then return jsonb_build_object('ok', false, 'stored', false); end if;
  if p_id is null or p_at is null then return jsonb_build_object('ok', false, 'stored', false); end if;
  -- Un reloj adelantado no inventa un "visto" del futuro ni uno atrasado más de 2 h.
  v_at := least(private.device_time(p_at), now());

  -- Los latidos de un mismo guarda van de uno en uno; nadie más toma este candado.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('beat:' || p_uid::text, 0));
  if exists (select 1 from public.guard_beats where id = p_id) then
    return jsonb_build_object('ok', true, 'stored', false, 'already', true);
  end if;

  v_site := private.guard_turn_site(p_uid, v_at);
  if v_site is null then return jsonb_build_object('ok', true, 'stored', false, 'off_turn', true); end if;
  select * into v_s from public.sites where id = v_site;

  if p_lat is not null and p_lng is not null and p_lat between -90 and 90 and p_lng between -180 and 180 then
    v_dist := private.photo_distance(p_lat, p_lng, v_s.lat, v_s.lng);
    v_inside := private.fix_inside(v_dist, v_s.radius_m, p_accuracy_m, p_is_mocked);
  end if;
  v_nogps := coalesce(v_perms ->> 'location', 'ok') <> 'ok' or coalesce((v_perms ->> 'gps_on')::boolean, true) = false;

  -- El puesto manda: el latido de un teléfono que no tiene el turno no cuenta como "el guarda está vivo".
  v_phone := private.duty_phone_says(p_uid, p_phone_key, v_inside);
  if v_phone = 'other_phone' then
    perform private.duty_phone_check(p_uid, p_phone_key, v_inside);  -- avisa; si falla, el teléfono reintenta
    return jsonb_build_object('ok', true, 'stored', false, 'other_phone', true,
                              'since', (select x.duty_since from private.guard_duty_phone x where x.guard_id = p_uid));
  end if;

  -- "Estuve dormido desde": solo vale si es anterior a este latido y de las últimas 24 h.
  if p_slept_from is not null and p_slept_from < v_at and p_slept_from > v_at - interval '24 hours' then
    v_slept := extract(epoch from (v_at - p_slept_from))::int;
  end if;

  -- Lo que el teléfono registró de su último corte. Va con el latido: private.presence_check
  -- lo encuentra cuando anota que la causa terminó.
  v_power := private.power_clean(p_power, v_at);

  select * into v_prev from public.guard_presence where guard_id = p_uid;
  insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, inside_site, distance_m, battery_pct, charging, perms,
                                  accuracy_m, is_mocked, phone_key, slept_s, app_build, phone_model, android, power, settled)
  values (p_id, p_uid, v_company, v_site, v_at, v_inside, v_dist, p_battery, p_charging, v_perms, p_accuracy_m, p_is_mocked, p_phone_key,
          v_slept, v_build, v_model, v_android, v_power, false);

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

  begin
    v_ans := private.beat_settle(p_id, true);
    if v_ans ? 'other_phone' then  -- con el candado, el turno ya era de otro: como si no hubiera entrado
      delete from public.guard_beats where id = p_id;
      delete from public.guard_presence where guard_id = p_uid;
      if v_prev.guard_id is not null then insert into public.guard_presence select v_prev.*; end if;
    end if;
    return v_ans;
  exception when others or query_canceled then  -- aquí no se consulta nada: ya puede no quedar plazo
    raise warning 'beat_settle, queda pendiente: %', sqlerrm;
    return jsonb_build_object('ok', true, 'stored', true, 'kept', true);
  end;
end $function$;

-- Termina los latidos que quedaron a medias. Es un procedimiento porque confirma cada uno por separado: mientras espera uno no
-- retiene candados de otro. Sin lock_timeout a propósito: "ocupado" se lo tragan varias funciones de alertas y el latido quedaría
-- terminado sin su alerta; el plazo vencido no se lo traga ninguna.
create procedure private.beat_finish() language plpgsql as $f$
declare
  v uuid;
  v_from timestamptz := clock_timestamp();
  v_err text;
begin
  for v in select b.id from public.guard_beats b where not b.settled and b.received_at > now() - interval '1 day' order by random() loop
    exit when clock_timestamp() - v_from > interval '20 seconds';
    v_err := null;
    begin
      perform private.beat_settle(v, false);
    exception
      when query_canceled then  -- se acabó el plazo: sigue pendiente, y nada corre ya sin plazo
        raise warning 'beat_finish: %', sqlerrm;
        return;
      when others then v_err := sqlerrm;
    end;
    perform private.server_error('beat_settle', coalesce('latido sin terminar: ' || v_err, 'latido terminado tarde'));
    commit;  -- cada latido por su cuenta: no retiene candados mientras espera el siguiente
  end loop;
end $f$;

revoke all on function private.duty_phone_says(uuid, uuid, boolean) from public, anon, authenticated, service_role;
revoke all on function private.beat_settle(uuid, boolean) from public, anon, authenticated, service_role;
revoke all on procedure private.beat_finish() from public, anon, authenticated, service_role;

-- 49 s: un intervalo que no usa otro reloj (docs/estabilidad.md).
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('beat-finish', '49 seconds', 'call private.beat_finish()');
  end if;
end $$;
