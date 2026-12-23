-- Ajustes del inicio de turno (contrato de turnos v2.0, aprobados por Isaac el 22 dic).
-- 1. R5: el turno iniciado con selfie y sin ubicación pasa a rojo con el tiempo rojo de "Guarda sin ubicación" de SU sitio
--    (private.presence_rule), no a los 10 minutos fijos. De fábrica son los mismos 10.
-- 2. R18: con la llave del teléfono vencida y otra persona ya mandada, el servidor pide otra llave en vez de dar la llegada por perdida,
--    y se la da a quien dijo que cubría (private.cover_arrival_due decide las dos cosas).
-- 3. R9 y R18: recibir, entregar y cambiar de puesto toman su hora de private.entry_at, la misma regla de la llegada, y el acta nace con
--    ella. Antes se recortaba a 2 horas y se escribía DESPUÉS de crear el acta: el turno anotaba la hora en que volvió la señal.
-- Funciona con el APK anterior: no manda p_clock y se le creen 2 horas, como en la llegada.

-- ───────── 1. Inicio sin ubicación: el tiempo del sitio ─────────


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
  v_in boolean;
  v_out boolean;
  v_red int;               -- el tiempo rojo de "Guarda sin ubicación" en ese sitio, en segundos
begin
  for v in select * from public.shift_verifications where location_state = 'pending' and created_at > now() - interval '2 days' loop
    v_at := coalesce(v.happened_at, v.created_at);
    select g.full_name, s.name into v_name, v_sname
      from public.profiles g, public.sites s where g.id = v.guard_id and s.id = v.site_id;
    select * into b from public.guard_beats x
     where x.guard_id = v.guard_id and x.site_id = v.site_id and x.happened_at >= v_at and x.inside_site is not null
       and (x.inside_site or not private.site_without_gps(v.site_id) or (select l.enabled from private.presence_rule('outside', v.site_id) l))
     order by x.happened_at limit 1;
    v_in := found and b.inside_site;
    v_out := found and not b.inside_site;
    select l.red_s into v_red from private.presence_rule('gps', v.site_id) l;
    if v_in then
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
    elsif now() - v_at >= make_interval(secs => v_red) and not private.site_without_gps(v.site_id) then
      update public.shift_verifications set location_state = 'timeout' where id = v.id;
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Pasó a roja: pasaron ' || round(v_red / 60.0) || ' minutos sin ninguna ubicación del guarda.'
       where source = 'verification' and source_id = v.id and reviewed_at is null;
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, photo_path)
      values (v.company_id, v.site_id, v.guard_id, 'verification', md5(v.id::text || '|sinubicacion')::uuid, 'red',
              'Inicio de turno sin ubicación (' || round(v_red / 60.0) || ' min)',
              coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda') || ' inició turno con selfie y sin GPS, y en ' || round(v_red / 60.0) || ' minutos '
              || 'no mandó ninguna ubicación. No se sabe si está en el puesto.', v.photo_path)
      on conflict (source, source_id) do nothing;
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
end $function$
;


-- Igual que antes; solo cambia el texto de la naranja, que decía 10 minutos.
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
                            else 'Se confirma con su primera ubicación; si pasan '
                                 || (select round(l.red_s / 60.0) from private.presence_rule('gps', p_site_id) l) || ' minutos sin ubicación pasa a roja.' end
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


-- ───────── 2. La llave del teléfono de quien dijo que cubría ─────────

-- ¿Dijo que cubría (ese turno, o alguno) y su llegada todavía puede contar? Aunque ya hayan mandado a otro: si escaneó sin internet, su aviso
-- llega después. Si cancelaron el turno, no: esa llegada ya no cuenta (Isaac, 22 dic) y no hace falta otra llave para anotarla. Hasta un día después del turno, lo mismo que private.entry_at guarda una hora.
create or replace function private.cover_arrival_due(p_user uuid, p_shift uuid default null)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.shift_events e join public.shifts sh on sh.id = e.shift_id and not sh.cancelled and sh.ends_at > now() - interval '24 hours'
                  where e.event = 'covered' and e.needs_arrival and e.covered_by = p_user and (p_shift is null or e.shift_id = p_shift)
                    and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id))
$$;
revoke all on function private.cover_arrival_due(uuid, uuid) from public, anon, authenticated;

-- Igual que antes, salvo la última línea: en un turno cancelado nadie "llegó primero", aunque haya escaneado antes de la cancelación.
CREATE OR REPLACE FUNCTION private.cover_was_first(p_user uuid, p_shift uuid, p_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select m.id
    from (select e.id, e.happened_at from public.shift_events e
           where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = p_user order by e.happened_at desc limit 1) m
    join public.shifts sh on sh.id = p_shift
   where p_at < (select min(n.happened_at) from public.shift_events n where n.event = 'covered' and n.shift_id = p_shift and n.happened_at > m.happened_at)
     and not exists (select 1 from public.shift_events n join public.shift_events x on x.ref_id = n.id and x.event in ('cover_arrived', 'cover_ended')
                      where n.event = 'covered' and n.shift_id = p_shift and n.happened_at >= m.happened_at)
     and not exists (select 1 from public.post_handovers h where h.post_id = private.shift_post(p_shift) and h.kind = 'reception' and h.created_at >= p_at)
     and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.actor_id = p_user and a.shift_id <> p_shift and a.happened_at > p_at)
     and not sh.cancelled
$function$;


CREATE OR REPLACE FUNCTION public.panic_ticket_issue(p_phone_key uuid DEFAULT NULL::uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_company uuid;
  v_token text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  -- Al supervisor o administrador solo mientras cubre un puesto o tiene una llegada por avisar: con ella su teléfono reporta que llegó y que
  -- sigue ahí. No le sirve para el pánico (private.panic_by_ticket exige guarda).
  if private.user_role() is distinct from 'guard'
     and not (coalesce(private.user_role()::text in ('supervisor', 'company_admin'), false)
              and (exists (select 1 from private.my_covers(v_uid) k where k.arrived_at is not null) or private.cover_arrival_due(v_uid))) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_company := private.user_company();
  insert into private.panic_tickets (token_hash, guard_id, company_id, phone_key)
  values (encode(extensions.digest(v_token, 'sha256'), 'hex'), v_uid, v_company, p_phone_key);
  delete from private.panic_tickets t
   where t.guard_id = v_uid
     and t.token_hash not in (select x.token_hash from private.panic_tickets x where x.guard_id = v_uid
                               order by x.issued_at desc limit 3);
  return v_token;
end $function$
;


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
  v_key_msg constant text := 'La llegada no se marcó: no se pudo comprobar este teléfono. Revise su conexión y toque otra vez.';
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
  -- Mandó una llave que ya no vale (venció o es de otra vez): que pida otra, antes de decidir si su llegada cuenta. Sin llave nadie notaría que
  -- el teléfono calló, y por eso no puede ganarle a quien mandaron después (R18).
  if p_ticket is not null and not v_app and private.cover_arrival_due(v_uid, p_shift) then
    return jsonb_build_object('ok', false, 'need_key', true, 'message', v_key_msg);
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
    -- No cuenta aunque haya escaneado antes de la cancelación (Isaac, 22 dic): queda anotada con su hora.
    v_late := 'el turno ya estaba cancelado';
  elsif v_scanned and p_ticket is not null and not v_app then
    v_late := 'el turno había terminado hace más de un día';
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

  -- El turno terminó hace más de un día: ya no se le da otra llave (arriba), y sin ella no se marca.
  if p_ticket is not null and not v_app then
    return jsonb_build_object('ok', false, 'message', v_key_msg);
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


-- ───────── 3. Recibir, entregar y cambiar de puesto con la hora de la llegada ─────────


-- El acta, que nace con su hora: de esa fila salen la llegada y la entrega del turno (disparadores). El resto es igual que antes.
-- p_at null = acta hecha en la web (inventario).
CREATE OR REPLACE FUNCTION private.submit_handover_do(p_post_id uuid, p_kind text, p_items jsonb, p_note text, p_device_id uuid, p_shift_id uuid, p_orders_seen boolean, p_lat double precision, p_lng double precision,
  p_client_id uuid, p_at timestamptz, p_offline boolean)
 RETURNS TABLE(r_id uuid, r_result text, r_severity text, r_detail text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  v_post public.site_posts%rowtype;
  v_site public.sites%rowtype;
  v_prev public.post_handovers%rowtype;
  v_compare uuid;
  v_related uuid;
  v_no_delivery boolean := false;
  v_id uuid;
  v_expected int;
  v_given int;
  rec record;
  v_status text;
  v_counted int;
  v_note text;
  v_exp_status text;
  v_exp_count int;
  v_base int;
  v_worse boolean;
  v_diff boolean;
  v_item_sev text;
  v_sev text;
  v_mismatch boolean := false;
  v_issues boolean := false;
  v_weapon boolean := false;
  v_license boolean;
  v_lines text[] := '{}';
  v_desc text;
  v_title text;
  v_result text;
begin
  if p_kind is null or p_kind not in ('delivery', 'reception', 'inventory') then
    raise exception 'tipo de acta inválido' using errcode = '22023';
  end if;
  -- Un acta a la vez por puesto.
  select * into v_post from public.site_posts where id = p_post_id and active for update;
  if not found then
    raise exception 'puesto no encontrado' using errcode = '42501';
  end if;
  select * into v_site from public.sites where id = v_post.site_id;

  if p_kind in ('delivery', 'reception') then
    if v_role is distinct from 'guard' or not v_site.active or not exists (
         select 1 from public.guard_sites gs
         where gs.site_id = v_site.id and gs.guard_id = v_uid and gs.active) then
      raise exception 'guarda no asignado a este sitio' using errcode = '42501';
    end if;
  elsif not coalesce(private.is_admin_of(v_site.company_id)
                     or (v_role = 'supervisor' and private.sees_site(v_site.id)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = v_site.id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;
  if p_shift_id is not null and not exists (
       select 1 from public.shifts s where s.id = p_shift_id and s.site_id = v_site.id and s.guard_id = v_uid) then
    raise exception 'turno inválido' using errcode = '22023';
  end if;

  -- Cada implemento activo del puesto debe venir exactamente una vez.
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    raise exception 'lista de implementos inválida' using errcode = '22023';
  end if;
  select count(*) into v_expected from public.site_implements where post_id = p_post_id and active;
  select count(distinct si.id) into v_given
    from jsonb_array_elements(p_items) as x(item)
    join public.site_implements si
      on si.id = private.try_uuid(x.item ->> 'implement_id') and si.post_id = p_post_id and si.active;
  if v_given <> v_expected or jsonb_array_length(p_items) <> v_expected then
    raise exception 'la lista de implementos está incompleta o no corresponde al puesto' using errcode = '22023';
  end if;

  -- ¿Contra qué se compara una recepción?
  if p_kind = 'reception' and v_post.guards_on_duty > 1 then
    -- Cupo mayor a 1: si ya lo tiene, nada; si está lleno, reemplaza al que lleva más tiempo (sin entrega);
    -- si hay lugar libre, se compara con la última entrega del puesto.
    if exists (select 1 from private.post_occupants(p_post_id) oc where oc.guard_id = v_uid) then
      null;
    elsif (select count(*) from private.post_occupants(p_post_id) oc where oc.guard_id <> v_uid)
          >= v_post.guards_on_duty then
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
  if found and p_kind = 'reception' and v_post.guards_on_duty = 1 then
    if v_prev.kind = 'reception' and v_prev.actor_id = v_uid then
      null;                               -- vuelve a recibir el mismo guarda: solo cuenta lo que empeoró
    elsif v_prev.kind = 'reception' then
      v_no_delivery := true;              -- el turno anterior recibió y nunca entregó
      v_related := v_prev.actor_id;
    else
      v_compare := v_prev.id;             -- entrega (o inventario) más reciente
      v_related := v_prev.actor_id;
    end if;
  end if;

  perform set_config('app.in_handover', 'on', true);

  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, shift_id, device_id,
                                     compared_to, orders_seen_at, note, lat, lng, created_at,
                                     client_id, happened_at, offline)
  values (v_site.company_id, v_site.id, p_post_id, p_kind, v_uid, p_shift_id, p_device_id, v_compare,
          case when p_orders_seen then coalesce(v_post.orders_updated_at, now()) end,
          left(private.norm_text(p_note), 1000), p_lat, p_lng, clock_timestamp(),
          p_client_id, p_at, p_offline)
  returning id into v_id;

  for rec in
    select si.id, si.status as cur_status, si.quantity, si.last_counted, si.label, si.serial,
           t.name as type_name, t.severity as type_sev, t.tracking, t.needs_weapon_license,
           x.item
    from public.site_implements si
    join public.implement_types t on t.id = si.type_id
    join jsonb_array_elements(p_items) as x(item) on private.try_uuid(x.item ->> 'implement_id') = si.id
    where si.post_id = p_post_id and si.active
    order by t.sort_order, t.name, si.label
  loop
    v_status := rec.item ->> 'status';
    if v_status is null or v_status not in ('ok', 'damaged', 'missing') then
      raise exception 'marca el estado de %', rec.type_name using errcode = '22023';
    end if;
    v_counted := null;
    if rec.tracking = 'count' then
      begin
        v_counted := (rec.item ->> 'counted')::int;
      exception when others then
        v_counted := null;
      end;
      if v_counted is null or v_counted not between 0 and 10000 then
        raise exception 'escribe cuántas unidades de % hay', rec.type_name using errcode = '22023';
      end if;
      if v_counted < rec.quantity then
        v_status := 'missing';          -- faltan unidades
      end if;
    end if;
    v_note := left(private.norm_text(rec.item ->> 'note'), 300);

    v_exp_status := null;
    v_exp_count := null;
    if v_compare is not null then
      select hi.status, hi.counted into v_exp_status, v_exp_count
        from public.post_handover_items hi
       where hi.handover_id = v_compare and hi.implement_id = rec.id;
    end if;

    insert into public.post_handover_items (handover_id, implement_id, status, counted, note,
                                            expected_status, expected_count)
    values (v_id, rec.id, v_status, v_counted, v_note, v_exp_status, v_exp_count);

    -- ¿Empeoró respecto a lo último que se sabía?
    v_base := least(coalesce(rec.last_counted, rec.quantity), rec.quantity);
    v_worse := private.status_rank(v_status) > private.status_rank(rec.cur_status)
               or (rec.tracking = 'count' and v_counted < v_base);
    -- ¿No cuadra con la entrega?
    v_diff := v_exp_status is not null and (
                private.status_rank(v_status) > private.status_rank(v_exp_status)
                or (rec.tracking = 'count' and v_exp_count is not null and v_counted < v_exp_count));

    v_item_sev := null;
    if v_worse then
      v_item_sev := case when v_status = 'missing' then rec.type_sev else private.sev_down(rec.type_sev) end;
    end if;
    if v_diff then
      v_mismatch := true;
      v_item_sev := private.sev_max(v_item_sev, 'orange');
      if v_status = 'missing' then
        v_item_sev := private.sev_max(v_item_sev, rec.type_sev);
      end if;
    end if;
    if v_status <> 'ok' then
      v_issues := true;
    end if;
    -- Recibe arma o munición (aunque sea incompleta).
    if rec.needs_weapon_license and (v_status <> 'missing' or coalesce(v_counted, 0) > 0) then
      v_weapon := true;
    end if;

    if v_item_sev is not null then
      v_sev := private.sev_max(v_sev, v_item_sev);
      v_desc := rec.type_name || coalesce(' ' || rec.label, '') || coalesce(' (serie ' || rec.serial || ')', '');
      v_lines := v_lines || (
        v_desc || ': '
        || case v_status when 'missing' then 'falta' when 'damaged' then 'mal estado' else 'bien' end
        || case when rec.tracking = 'count' then ' (' || v_counted || ' de ' || rec.quantity || ')' else '' end
        || case when v_diff then ' · la entrega decía '
                  || case v_exp_status when 'missing' then 'falta' when 'damaged' then 'mal estado' else 'bien' end
                  || case when v_exp_count is not null then ' (' || v_exp_count || ')' else '' end
                else '' end
        || coalesce(' — ' || v_note, ''));
    end if;

    update public.site_implements
       set status = v_status, status_note = v_note, status_at = now(),
           last_counted = coalesce(v_counted, last_counted)
     where id = rec.id
       and (status is distinct from v_status or status_note is distinct from v_note
            or (v_counted is not null and last_counted is distinct from v_counted));
  end loop;

  if v_no_delivery then
    v_sev := private.sev_max(v_sev, 'orange');
    v_lines := array_prepend('El turno anterior no entregó el puesto', v_lines);
  end if;
  if p_kind = 'reception' and v_weapon then
    select exists (
      select 1 from public.documents d
      join public.document_types t on t.id = d.type_id
      where d.profile_id = v_uid and t.key = 'weapon_license' and d.expires_on >= current_date)
    into v_license;
    if not v_license then
      v_sev := 'red';
      v_lines := array_prepend('Recibió un arma sin licencia de portación vigente', v_lines);
    end if;
  end if;

  v_result := case when v_mismatch then 'mismatch' when v_issues then 'issues' else 'ok' end;
  update public.post_handovers set result = v_result, severity = v_sev where id = v_id;

  if v_sev is not null then
    v_title := case
      when v_license is false then 'Arma sin licencia vigente'
      when v_mismatch then 'El relevo no cuadra'
      when v_no_delivery then 'Relevo sin entrega'
      when p_kind = 'delivery' then 'Entrega con novedades'
      when p_kind = 'inventory' then 'Inventario con novedades'
      else 'Recepción con novedades' end;
    insert into public.alerts (company_id, site_id, post_id, guard_id, related_guard_id, source, source_id,
                               severity, title, detail)
    values (v_site.company_id, v_site.id, p_post_id, case when v_role = 'guard' then v_uid end, v_related,
            'handover', v_id, v_sev, v_title || ' · ' || v_post.name, array_to_string(v_lines, E'\n'));
  end if;

  perform set_config('app.in_handover', 'off', true);
  return query select v_id, v_result, v_sev, nullif(array_to_string(v_lines, E'\n'), '');
end $function$
;


create or replace function public.submit_handover(p_post_id uuid, p_kind text, p_items jsonb, p_note text default null, p_device_id uuid default null,
  p_shift_id uuid default null, p_orders_seen boolean default false, p_lat double precision default null, p_lng double precision default null)
returns table (r_id uuid, r_result text, r_severity text, r_detail text)
language sql security definer set search_path to '' as $$
  select * from private.submit_handover_do(p_post_id, p_kind, p_items, p_note, p_device_id, p_shift_id, p_orders_seen, p_lat, p_lng, null, null, false)
$$;

drop function public.record_handover(uuid, uuid, text, jsonb, text, uuid, uuid, boolean, double precision, double precision, timestamptz, uuid);

CREATE OR REPLACE FUNCTION public.record_handover(p_client_id uuid, p_post_id uuid, p_kind text, p_items jsonb, p_note text DEFAULT NULL::text, p_device_id uuid DEFAULT NULL::uuid, p_shift_id uuid DEFAULT NULL::uuid, p_orders_seen boolean DEFAULT false, p_lat double precision DEFAULT NULL::double precision, p_lng double precision DEFAULT NULL::double precision, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_phone_key uuid DEFAULT NULL::uuid, p_clock jsonb DEFAULT NULL::jsonb)
 RETURNS TABLE(r_id uuid, r_result text, r_severity text, r_detail text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  h public.post_handovers%rowtype;
  rec record;
  v_co uuid;
  v_site uuid;
  v_strict boolean;
  v_at timestamptz;
  v_sure boolean;          -- ¿esa hora es de fiar? Si no, vale la de llegada del aviso
  v_arrival public.shift_events%rowtype;
begin
  if p_client_id is not null then
    select * into h from public.post_handovers where client_id = p_client_id;
    if found then
      if h.actor_id is distinct from (select auth.uid()) then
        raise exception 'no autorizado' using errcode = '42501';
      end if;
      return query select h.id, h.result, h.severity,
        (select a.detail from public.alerts a where a.source = 'handover' and a.source_id = h.id);
      return;
    end if;
  end if;
  select t.at, t.sure into v_at, v_sure from private.entry_at(p_happened_at, p_clock) t;
  if p_kind = 'delivery' then
    -- Nadie entrega antes de recibir: si la hora de su recepción no se pudo comprobar (vale la de cuando entró), la entrega va después.
    v_at := greatest(v_at, (select coalesce(x.happened_at, x.created_at) from public.post_handovers x
                             where x.post_id = p_post_id and x.actor_id = (select auth.uid()) and x.kind = 'reception'
                             order by x.created_at desc limit 1));
  end if;
  if p_kind = 'reception' then
    select p.company_id into v_co from public.profiles p where p.id = (select auth.uid());
    v_strict := private.shift_rule(v_co, 'strict_start')
                and coalesce(current_setting('app.rotation', true), 'off') <> 'on';
    if v_strict or (p_phone_key is not null and not private.is_offline(v_at)) then
      select sp.site_id into v_site from public.site_posts sp where sp.id = p_post_id;
      -- Estricto: recibir el puesto exige haber iniciado turno (llegada aceptada, no rechazada ni fuera/sin ubicación).
      if v_strict and private.user_role() = 'guard' and v_site is not null
         and not exists (select 1 from public.shift_verifications v
                          where v.guard_id = (select auth.uid()) and v.site_id = v_site and v.kind = 'shift_start'
                            and v.created_at > now() - interval '14 hours'
                            and (v.location_state is null or v.location_state in ('pending', 'confirmed'))) then
        raise exception 'primero inicie su turno en el puesto: falta su llegada aceptada' using errcode = '22023';
      end if;
      if v_site is not null and private.phones_required_for(v_co, v_site)
         and not exists (select 1 from public.company_phones f
                          where f.company_id = v_co and f.phone_key = p_phone_key and f.status = 'approved')
         and not private.phone_grant_ok(v_co, (select auth.uid()), true) then
        raise exception 'teléfono no registrado' using errcode = '22023';
      end if;
    end if;
  end if;
  -- El puesto manda: de turno en otro teléfono vivo, desde este no se recibe otro puesto.
  if p_kind = 'reception' then perform private.duty_phone_guard(p_phone_key); end if;
  select * into rec from private.submit_handover_do(p_post_id, p_kind, p_items, p_note, p_device_id, p_shift_id, p_orders_seen, p_lat, p_lng,
                                                    p_client_id, v_at, private.is_offline(v_at));
  -- El teléfono con el que recibe queda como el del turno: otro teléfono suyo no se lo puede quedar en silencio.
  if p_kind = 'reception' and private.user_role() = 'guard' then
    perform private.duty_phone_check((select auth.uid()), p_phone_key, null);
  end if;
  -- Igual que al iniciar turno: una hora que no se puede comprobar queda "Hora por revisar" si de ella sale la llegada.
  if not v_sure then
    select * into v_arrival from public.shift_events e where e.event = 'arrival' and e.source_id = rec.r_id;
    if v_arrival.id is not null then
      perform private.shift_apply(v_arrival.shift_id, 'clock_flag', 'app', now(), v_arrival.guard_id,
        'El teléfono marcaba ' || private.hora(v_arrival.company_id, p_happened_at) || ' y no se puede comprobar: se anotó la hora en que llegó el aviso.',
        null, v_arrival.id, v_arrival.guard_id, v_arrival.site_id, null, null, null, v_arrival.id);
    end if;
  end if;
  return query select rec.r_id, rec.r_result, rec.r_severity, rec.r_detail;
end $function$
;


drop function public.rotate_post(uuid, uuid, jsonb, uuid, jsonb, boolean, uuid, double precision, double precision, timestamptz);

CREATE OR REPLACE FUNCTION public.rotate_post(p_client_id uuid, p_from_post uuid, p_from_items jsonb, p_to_post uuid, p_to_items jsonb, p_orders_seen boolean DEFAULT false, p_shift_id uuid DEFAULT NULL::uuid, p_lat double precision DEFAULT NULL::double precision, p_lng double precision DEFAULT NULL::double precision, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_clock jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
                                                null, null, p_shift_id, false, p_lat, p_lng, p_happened_at, null, p_clock);
    v_delivered := true;
  end if;
  select * into r from public.record_handover(v_to_client, p_to_post, 'reception', coalesce(p_to_items, '[]'::jsonb),
                                              null, null, p_shift_id, p_orders_seen, p_lat, p_lng, p_happened_at, null, p_clock);
  perform set_config('app.rotation', 'off', true);

  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  select gen_random_uuid(), sp.company_id, sp.site_id, p_to_post, v_uid, pr.full_name, 'Guarda', 'relevo',
         coalesce(pr.full_name, 'El guarda') || ' cambió de puesto: '
         || coalesce((select name from public.site_posts where id = p_from_post), 'sin puesto') || ' → ' || sp.name
         || case when p_from_post is not null and not v_delivered then ' (el puesto anterior ya lo tenía otro guarda)' else '' end,
         (select t.at from private.entry_at(p_happened_at, p_clock) t)
    from public.site_posts sp left join public.profiles pr on pr.id = v_uid
   where sp.id = p_to_post;

  return jsonb_build_object(
    'delivery', case when v_delivered then jsonb_build_object('id', d.r_id, 'result', d.r_result, 'severity', d.r_severity, 'detail', d.r_detail) end,
    'reception', jsonb_build_object('id', r.r_id, 'result', r.r_result, 'severity', r.r_severity, 'detail', r.r_detail),
    'delivered', v_delivered);
end $function$
;


-- El aviso a quien perdió el puesto dice la hora en que el otro recibió, la misma con que queda en la bitácora.
CREATE OR REPLACE FUNCTION private.handover_displace()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_cupo int;
  v_post text;
  v_by text;
  v_hm text;
  o record;
begin
  if new.kind <> 'reception' or new.actor_id is null then return null; end if;
  select sp.guards_on_duty, sp.name into v_cupo, v_post from public.site_posts sp where sp.id = new.post_id;
  select pr.full_name into v_by from public.profiles pr where pr.id = new.actor_id;
  v_hm := private.hora(new.company_id, coalesce(new.happened_at, new.created_at));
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
end $function$
;


revoke all on function private.submit_handover_do(uuid, text, jsonb, text, uuid, uuid, boolean, double precision, double precision, uuid, timestamptz, boolean) from public, anon, authenticated;
revoke all on function public.record_handover(uuid, uuid, text, jsonb, text, uuid, uuid, boolean, double precision, double precision, timestamptz, uuid, jsonb),
  public.rotate_post(uuid, uuid, jsonb, uuid, jsonb, boolean, uuid, double precision, double precision, timestamptz, jsonb) from public, anon;
grant execute on function public.record_handover(uuid, uuid, text, jsonb, text, uuid, uuid, boolean, double precision, double precision, timestamptz, uuid, jsonb),
  public.rotate_post(uuid, uuid, jsonb, uuid, jsonb, boolean, uuid, double precision, double precision, timestamptz, jsonb) to authenticated;
