-- Paso 1 de 2. A qué hora pasó algo que llega tarde lo decide una sola función: private.note_hour.
-- Diseño: docs/disenos/la-hora-del-toque.md. Pruebas: supabase/tests/hora_del_toque.sql, hora_del_toque_igual_que_antes.sql,
-- hora_del_toque_listas.sql y una_regla_un_dueno.sql.
--
-- Causa: cuatro funciones contestaban a qué hora pasó algo (private.device_time, private.device_time_stale, private.entry_at y
-- private.is_offline) y tres más tenían su copia (private.cover_auto_arrive, private.shift_apply y private.panic_position_set). No
-- coincidían, y al pasar su límite inventaban una hora: lo de hace 10 horas quedaba escrito "hace 2".
-- Corrección: esta regla se decidía en 7 lugares y queda en 1. Una hora que no se puede comprobar se conserva y deja constancia; para
-- decidir un turno sigue valiendo la de entrada.
--
-- Este paso crea lo nuevo y cambia las que preguntan. Lo viejo se borra en el paso 2, cuando termine lo que ya había empezado.
-- barrera: quita líneas de private.shift_apply: su copia de "una hora del futuro no existe"; quien la llama ya trae la hora de private.note_hour
-- barrera: quita líneas de private.panic_create: las tres llamadas a private.device_time; la hora sale una sola vez de private.note_hour
-- barrera: quita líneas de public.shift_cover_arrive: la llamada a private.entry_at; pregunta a private.note_hour con el mismo piso, guardado antes en v_sent
-- barrera: quita líneas de public.cover_delay: la llamada a private.entry_at y su propio "si no trae hora, ahora"; las dos cosas las contesta private.note_hour, con la misma hora de verdad (clock_timestamp)
-- barrera: quita líneas de public.report_op_saved: nada, el mismo update quedó unos renglones más abajo; antes busca la alerta para saber su sitio

-- ───────────────────────── 1. La dueña ─────────────────────────
create function private.note_hour(p_said timestamptz, p_clock jsonb default null, p_floor timestamptz default null, p_now timestamptz default now(),
  out at timestamptz, out decides_at timestamptz, out sure boolean, out said timestamptz, out late boolean)
language sql stable set search_path = ''
as $$
  -- Solo calcula. p_clock es lo que el teléfono sabe de su reloj: age_s, cuántos segundos contó desde el toque; sent, qué hora marcaba al
  -- enviar; good_at, su último contacto con el servidor. p_floor: antes de esa hora no pudo ser.
  -- El número de fila es el de la tabla del diseño.
  select case when f.n in (2, 5, 6, 7) then least(f.t, p_now) else p_now end,
         case when f.n in (2, 5, 6) then least(f.t, p_now) else p_now end,
         f.n not in (4, 7, 8),
         least(coalesce(f.t, p_now), p_now),
         -- Una hora vieja sin comprobar nunca pasa por reciente.
         f.n in (7, 8) or (f.n in (2, 5, 6) and f.t < p_now - interval '5 minutes')
    from (select c.t,
                 case when p_said is null then 1
                      when c.age >= 0 then 2
                      when c.t > p_now + interval '5 minutes' then 4
                      when c.t > p_now then 3
                      when c.since is not null and c.t >= c.since - interval '1 minute' then 5
                      when c.since is null and c.t >= p_now - interval '2 hours' - interval '1 minute' then 6
                      when c.t >= p_now - interval '48 hours' then 7
                      else 8 end as n
            from (select a.age,
                         greatest((p_clock ->> 'good_at')::timestamptz, p_floor) as since,
                         case when a.age >= 0 and abs(extract(epoch from p_now - p_said) - a.age) >= 60 then p_now - make_interval(secs => a.age)
                              when a.age < 0 and abs(extract(epoch from p_now - (p_clock ->> 'sent')::timestamptz)) >= 60
                                then p_said + (p_now - (p_clock ->> 'sent')::timestamptz)
                              else p_said end as t
                    from (select coalesce((p_clock ->> 'age_s')::double precision, -1) as age) a) c) f
$$;
comment on function private.note_hour is 'Única que decide a qué hora pasó algo que mandó un teléfono (docs/disenos/la-hora-del-toque.md). at: la que se escribe; decides_at: la que decide un turno; sure: si se comprobó; said: la dicha, nunca del futuro, solo para el pánico; late: si entró tarde.';

-- ───────────────────────── 2. La constancia de lo que no se pudo comprobar ─────────────────────────
create table private.note_receipts (
  id uuid primary key,
  person_id uuid,
  company_id uuid not null,  -- sus llaves a empresas y sitios se ponen al final (sección 7)
  site_id uuid,
  kind text not null,
  ref_id uuid,
  said_at timestamptz not null,
  clock jsonb,
  arrived_at timestamptz not null default now()
);
create index note_receipts_ref_idx on private.note_receipts (ref_id);
create index note_receipts_company_idx on private.note_receipts (company_id);
create index note_receipts_site_idx on private.note_receipts (site_id);
alter table private.note_receipts enable row level security;
revoke all on private.note_receipts from public, anon, authenticated;
comment on table private.note_receipts is 'Un renglón por cada hora de teléfono que no se pudo comprobar, con las dos horas. No guarda lo que decía la anotación. Solo escribe private.note_take.';
comment on column private.note_receipts.person_id is 'Quien lo mandó. Sin llave a profiles: una garita es un aparato, no una persona.';

create function private.note_take(p_kind text, p_ref uuid, p_site uuid, p_said timestamptz, p_clock jsonb default null, p_floor timestamptz default null, p_now timestamptz default now(),
  out at timestamptz, out decides_at timestamptz, out sure boolean, out said timestamptz, out late boolean)
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_site uuid;
  v_company uuid;
begin
  select h.at, h.decides_at, h.sure, h.said, h.late into at, decides_at, sure, said, late from private.note_hour(p_said, p_clock, p_floor, p_now) h;
  if sure then return; end if;
  select s.id, s.company_id into v_site, v_company from public.sites s where s.id = p_site;
  -- El mismo envío otra vez no hace otro renglón.
  insert into private.note_receipts (id, person_id, company_id, site_id, kind, ref_id, said_at, clock)
  values (md5(concat_ws('|', 'note', v_uid, p_kind, p_ref, extract(epoch from p_said)))::uuid, v_uid, coalesce(v_company, private.user_company()),
          v_site, p_kind, p_ref, p_said, p_clock)
  on conflict (id) do nothing;
end $$;
comment on function private.note_take is 'Le pregunta la hora a private.note_hour y, si no se pudo comprobar, deja constancia. Única que escribe en private.note_receipts. Se llama al escribir el hecho: un envío repetido no la llama.';

create function public.note_doubts(p_refs uuid[])
returns table(ref_id uuid, kind text, said_at timestamptz, arrived_at timestamptz)
language sql stable security definer set search_path = ''
as $$
  with r as (select n.* from private.note_receipts n where n.ref_id = any (p_refs)),
       s as (select d.site_id from (select distinct r.site_id from r) d where private.site_role(d.site_id) is not null)
  select r.ref_id, r.kind, r.said_at, r.arrived_at from r join s on s.site_id = r.site_id
$$;
comment on function public.note_doubts is 'De los registros que se están mirando, cuáles tienen la hora sin comprobar, con las dos horas. Solo supervisor del sitio, administración y monitoreo.';
revoke all on function private.note_hour(timestamptz, jsonb, timestamptz, timestamptz), private.note_take(text, uuid, uuid, timestamptz, jsonb, timestamptz, timestamptz),
  public.note_doubts(uuid[]) from public, anon, authenticated;
grant execute on function public.note_doubts(uuid[]) to authenticated;

-- ───────────────────────── 3. Las 17 que dejan constancia si la hora no se pudo comprobar ─────────────────────────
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
  v_nosig boolean;         -- entró tarde y se sabe a qué hora fue: se guardó sin señal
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
  select t.decides_at, t.sure, t.sure and t.late into v_at, v_sure, v_nosig
    from private.note_take('verification', coalesce(p_client_id, p_site_id), p_site_id, p_happened_at, p_clock) t;
  select p.company_id into v_co from public.profiles p where p.id = (select auth.uid());
  v_strict := p_kind = 'shift_start' and private.shift_rule(v_co, 'strict_start');

  -- El puesto manda: ya de turno en otro teléfono vivo, desde este no se inicia otro turno.
  if p_kind = 'shift_start' then perform private.duty_phone_guard(p_phone_key); end if;
  -- Candado de teléfonos. Estricto: SIEMPRE se valida (un registro atrasado ya no lo salta).
  if p_kind = 'shift_start' and (v_strict or not v_nosig) then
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
    v_lat, v_lng, p_fallback_reason, p_photo_path, v_proof, p_client_id, v_at, v_nosig);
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
end $function$;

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
  v_nosig boolean;         -- entró tarde y se sabe a qué hora fue: se guardó sin señal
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
  select t.decides_at, t.sure, t.sure and t.late into v_at, v_sure, v_nosig
    from private.note_take('handover', coalesce(p_client_id, p_post_id),
                           (select sp.site_id from public.site_posts sp where sp.id = p_post_id), p_happened_at, p_clock) t;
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
    if v_strict or (p_phone_key is not null and not v_nosig) then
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
                                                    p_client_id, v_at, v_nosig);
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
end $function$;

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
  v_delivery jsonb;  -- solo si entregó; `d` sin asignar no se puede leer, ni dentro de un `case` que no se cumple
  r record;
  v_delivered boolean := false;
  v_log uuid := gen_random_uuid();
begin
  if p_client_id is null or p_to_post is null then
    raise exception 'datos incompletos' using errcode = '22023';
  end if;
  if p_from_post is not distinct from p_to_post then
    raise exception 'elija un puesto distinto al suyo' using errcode = '22023';
  end if;
  v_to_client := md5(p_client_id::text || '|to')::uuid;
  perform private.post_move_lock(v_uid, array[p_from_post, p_to_post]);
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
  if p_from_post is not null and exists (select 1 from private.post_people(p_from_post) oc where oc.guard_id = v_uid and oc.reception_id is not null) then
    select * into d from public.record_handover(p_client_id, p_from_post, 'delivery', coalesce(p_from_items, '[]'::jsonb),
                                                null, null, p_shift_id, false, p_lat, p_lng, p_happened_at, null, p_clock);
    v_delivered := true;
    v_delivery := jsonb_build_object('id', d.r_id, 'result', d.r_result, 'severity', d.r_severity, 'detail', d.r_detail);
  end if;
  select * into r from public.record_handover(v_to_client, p_to_post, 'reception', coalesce(p_to_items, '[]'::jsonb),
                                              null, null, p_shift_id, p_orders_seen, p_lat, p_lng, p_happened_at, null, p_clock);
  perform set_config('app.rotation', 'off', true);

  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  select v_log, sp.company_id, sp.site_id, p_to_post, v_uid, pr.full_name, 'Guarda', 'relevo',
         coalesce(pr.full_name, 'El guarda') || ' cambió de puesto: '
         || coalesce((select name from public.site_posts where id = p_from_post), 'sin puesto') || ' → ' || sp.name
         || case when p_from_post is not null and not v_delivered then ' (el puesto anterior ya lo tenía otro guarda)' else '' end,
         (select t.decides_at from private.note_take('rotate', v_log, sp.site_id, p_happened_at, p_clock) t)
    from public.site_posts sp left join public.profiles pr on pr.id = v_uid
   where sp.id = p_to_post;

  return jsonb_build_object(
    'delivery', v_delivery,
    'reception', jsonb_build_object('id', r.r_id, 'result', r.r_result, 'severity', r.r_severity, 'detail', r.r_detail),
    'delivered', v_delivered);
end $function$;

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
  v_role text;
  v_dist real;
  v_radius int;
  v_inside boolean;
  -- La llave la tiene el servicio del teléfono, el que después dice si sigue ahí: con ella su silencio cuenta, y sin ella no se
  -- puede marcar sin ubicación (R17). El APK anterior no la manda (null): le vale solo con GPS adentro.
  v_no_gps boolean;
  v_entry text;            -- cómo entró con el QR de la entrada (null = aquí no aplica)
  v_tap timestamptz := (p_entry ->> 'at')::timestamptz;
  v_at timestamptz;
  v_sure boolean;          -- ¿esa hora es de fiar? (private.note_hour)
  v_sent timestamptz;      -- cuándo lo mandaron: antes de eso no pudo llegar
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
  v_role := private.acting_role(v_site.id);
  -- A quien nunca mandaron a este turno se le contesta sin hacer esperar a nadie.
  if not exists (select 1 from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = v_uid) then
    raise exception '%', private.cover_not_yours(v_uid, p_shift) using errcode = '42501';
  end if;
  -- (PR 213) El candado del sitio ANTES de leer quién cubre: todo lo que se decide abajo (¿sigue yendo esta persona?, ¿la
  -- cambiaron?, ¿ya terminó?) se decide con él en la mano.
  perform private.cover_arrive_lock(v_uid, p_shift);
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
  select max(e.happened_at) into v_sent from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = v_uid;
  select t.decides_at, t.sure into v_at, v_sure from private.note_hour(v_tap, p_clock, v_sent) t;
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
      raise exception '%', private.cover_not_yours(v_uid, p_shift) using errcode = '42501';
    end if;
    v_late := case when sh.cancelled then 'el turno ya estaba cancelado'
                   when cov.covered_by <> v_uid and not exists (select 1 from public.shift_events x where x.event = 'cover_ended' and x.ref_id = cov.id)
                     then 'ya cubría ' || coalesce(cov.covered_by_name, 'otra persona')
                   else 'la cobertura ya había terminado' end;
  elsif exists (select 1 from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = cov.id) then
    -- El GPS lo marcó antes de que entrara el escaneo: la hora en que escaneó también se guarda.
    if v_scanned then
      perform private.entry_scan_add(v_eid, v_uid, v_site.id, p_shift, 'cover', private.entry_mode(v_site.id, p_entry, v_at), v_at, v_photo, p_entry, v_tap, v_sure);
      -- Aquí solo se escribe el escaneo: la duda es de él y no de la llegada, que ya tenía su hora.
      perform private.note_take('cover_scan', v_eid, v_site.id, v_tap, p_clock, v_sent);
    end if;
    return jsonb_build_object('ok', true, 'already', true, 'photo_path', case when v_scanned then v_photo end);
  elsif sh.cancelled then
    if not v_scanned then
      raise exception '%', private.cover_not_yours(v_uid, p_shift) using errcode = '22023';
    end if;
    -- No cuenta aunque haya escaneado antes de la cancelación (Isaac, 22 dic): queda anotada con su hora.
    v_late := 'el turno ya estaba cancelado';
  elsif v_scanned and p_ticket is not null and not v_app then
    v_late := 'el turno había terminado hace más de un día';
  end if;
  if v_late is not null then
    select full_name into v_name from public.profiles where id = v_uid;
    perform private.entry_scan_add(v_eid, v_uid, v_site.id, p_shift, 'cover', private.entry_mode(v_site.id, p_entry, v_at), v_at, v_photo, p_entry, v_tap, v_sure, v_late);
    perform private.note_take('cover_scan', v_eid, v_site.id, v_tap, p_clock, v_sent);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline',
           coalesce(v_name, 'Quien cubría') || ' marcó su llegada en la entrada a las ' || private.hora(v_site.company_id, v_at)
           || '. Su aviso entró a las ' || private.hora(v_site.company_id, now()) || ', cuando ' || v_late || '.'
      from public.alerts a
     where a.case_state <> 'closed' and (a.shift_id = p_shift and a.kind = 'quien_cubria_no_llego'
           or a.cover_event in (select e.id from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift));
    return jsonb_build_object('ok', true, 'late', true, 'photo_path', v_photo,
      'message', 'Su llegada de las ' || private.hora(v_site.company_id, v_at) || ' quedó registrada para la administración, pero ' || v_late || ': usted no está cubriendo el puesto. ' || private.cover_what_now(v_uid, not v_site.active));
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
  perform private.note_take('cover_arrive', p_shift, v_site.id, v_tap, p_clock, v_sent);
  if v_entry is not null then
    perform private.entry_scan_add(v_eid, v_uid, v_site.id, p_shift, 'cover', v_entry, greatest(v_at, cov.happened_at), v_photo, p_entry, v_tap, v_sure);
  end if;
  return jsonb_build_object('ok', true, 'distance_m', round(v_dist), 'at', now(),
    'photo_path', case when v_entry is not null then v_photo end);
end $function$;

CREATE OR REPLACE FUNCTION public.cover_cant_arrive(p_shift uuid, p_reason text, p_note text DEFAULT NULL::text, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_clock jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  e public.shift_events%rowtype;
  v_name text;
  v_role text;
  v_note text := left(nullif(btrim(coalesce(p_note, '')), ''), 200);
  v_why text;
  v_site public.sites%rowtype;
  v_text text;
  v_at timestamptz;
  v_now constant timestamptz := clock_timestamp();  -- la hora de verdad: a quien mandaron se le anota con ella
  v_tap timestamptz;       -- la hora del toque
begin
  select t.decides_at into v_tap from private.note_hour(p_happened_at, p_clock, null, v_now) t;
  e := private.cover_at_tap(v_uid, p_shift, v_tap);
  if e.id is null then
    raise exception 'Usted no va en camino a cubrir este turno.' using errcode = '42501';
  end if;
  v_role := private.acting_role(e.site_id);
  if exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id) then
    raise exception 'Usted ya marcó su llegada. Para dejar el puesto use "Me voy".' using errcode = '22023';
  end if;
  -- Ya no iba (lo dijo antes, o lo cambiaron por otra persona): no hay nada que avisar.
  if not private.cover_open(e.id) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  v_why := case p_reason when 'averia' then 'Accidente o avería' when 'emergencia' then 'Emergencia' when 'otro' then v_note end;
  if v_why is null or length(v_why) < 3 then
    raise exception 'Diga por qué no puede llegar (mínimo 3 letras).' using errcode = '22023';
  end if;
  if p_reason <> 'otro' and v_note is not null then v_why := v_why || ' · ' || v_note; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  select * into v_site from public.sites where id = e.site_id;
  v_at := greatest(v_tap, e.happened_at);
  v_text := coalesce(v_name, 'Quien iba a cubrir') || ' avisó a las ' || private.hora(e.company_id, v_at)
            || ' que no puede llegar a cubrir ' || v_site.name || ': ' || v_why;
  -- Mismo candado que cubrir: si en ese instante lo están reemplazando, uno de los dos espera y ve lo que hizo el otro.
  perform private.cover_lock(e.site_id);
  if not private.cover_stand_down(e.id, v_text, 'app', v_at, v_uid, v_name, v_role) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  perform private.note_take('cover_cant', p_shift, e.site_id, p_happened_at, p_clock, null, v_now);
  -- A quién le suena y si sube lo decide la dueña del compromiso; el motivo queda en el caso.
  perform private.alert_commit('no_puede', p_event => e.id, p_note => v_why, p_by => v_uid);
  -- Si otra persona ya llegó y el caso está "Cubierto, por decidir", no suena nada, pero el aviso queda escrito en el caso:
  -- la administración ve ahí cómo se resolvió.
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'timeline', left(v_text, 600)
    from public.alerts a
   where a.site_id = e.site_id and a.source in ('relief', 'late_start') and a.attend_state = 'cumplido'
     and a.resolved_at is null and a.case_state <> 'closed'
     and a.post_id is not distinct from private.shift_post(e.shift_id);
  -- Quien lo mandó se entera siempre, aunque esa alerta no le suene (monitoreo, administración) o ya esté cerrada.
  if e.actor_id is distinct from v_uid
     and not exists (select 1 from public.alerts a cross join lateral private.alert_alarm_plan(a.id) p
                      where a.id in (select private.cover_alerts(e.site_id, private.shift_post(e.shift_id), (select s.guard_id from public.shifts s where s.id = e.shift_id)))
                        and p.step <= a.step and e.actor_id = any(p.who) and private.alert_hold(a, e.actor_id) is null) then
    perform private.push_enqueue(e.actor_id, e.company_id, 'alert',
      '🔴 ' || coalesce(v_name, 'Quien iba') || ' no puede llegar a ' || v_site.name,
      v_why || '. Si al puesto le sigue faltando guarda, mande a otra persona.',
      'cover_cant:' || e.id::text, jsonb_build_object('site_id', e.site_id, 'shift_id', e.shift_id), interval '12 hours');
  end if;
  return jsonb_build_object('ok', true);
end $function$;

CREATE OR REPLACE FUNCTION public.cover_delay(p_id uuid, p_shift uuid, p_eta timestamp with time zone, p_note text, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_clock jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  e public.shift_events%rowtype;
  t record;
  v_note text := left(btrim(coalesce(p_note, '')), 200);
  v_mins int;
  v_now constant timestamptz := clock_timestamp();  -- la hora de verdad: a quien mandaron se le anota con ella
  v_tap timestamptz;
  v_till timestamptz;
  v_ans text;
  v_who text := private.cover_off_who(v_uid);
  v_next text;
begin
  select x.decides_at into v_tap from private.note_hour(p_happened_at, p_clock, null, v_now) x;
  -- El mismo envío del que habla el aviso, con la misma regla de "No puedo llegar".
  e := private.cover_at_tap(v_uid, p_shift, v_tap);
  if e.id is null then
    raise exception 'Usted no va en camino a cubrir este turno.' using errcode = '42501';
  end if;
  if length(v_note) < 3 then
    raise exception 'Diga por qué se atrasa (mínimo 3 letras).' using errcode = '22023';
  end if;
  perform private.cover_lock(e.site_id);
  if exists (select 1 from public.shift_cover_eta c where c.event_id = e.id and p_id = any(c.delay_ids)) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  if exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id) then
    return jsonb_build_object('ok', true, 'answer', 'llego', 'message', 'Usted ya marcó su llegada: no hace falta avisar.');
  end if;
  if not private.cover_open(e.id) then
    select * into t from private.cover_off_text(e.id);
    return jsonb_build_object('ok', true, 'answer', 'ya_no_va', 'message', coalesce(t.body, 'Usted ya había avisado que no puede llegar.'));
  end if;
  select c.cover_arrival_minutes into v_mins from public.companies c where c.id = e.company_id;
  select m.till into v_till from private.cover_promise(e.id) m;
  if p_eta is null or p_eta <= v_till then
    raise exception 'Elija una hora después de las %, que es la que ya tiene.', private.hora(e.company_id, v_till) using errcode = '22023';
  end if;
  if p_eta > v_tap + make_interval(mins => v_mins + 1) then
    raise exception 'La hora de llegada debe ser dentro de los próximos % minutos.', v_mins using errcode = '22023';
  end if;
  v_ans := private.cover_link(e.id, e.shift_id, p_eta, v_note, e.id);
  update public.shift_cover_eta set delay_ids = delay_ids || p_id where event_id = e.id;
  perform private.note_take('cover_delay', p_shift, e.site_id, p_happened_at, p_clock, null, v_now);
  v_next := private.cover_decides(e.id);
  return jsonb_build_object('ok', true, 'answer', v_ans, 'until', case when v_ans = 'callada' then p_eta else v_till end,
    'message', case v_ans
      when 'callada' then 'Listo: ahora lo esperan a las ' || private.hora(e.company_id, p_eta) || '.'
      when 'suena' then 'La hora ya se había cambiado una vez. Se avisó a ' || v_next || ', que decide si lo esperan o va otra persona.' || coalesce(' Llame a ' || v_who || '.', '')
      else 'Su aviso llegó cuando la alerta ya había sonado. Le van a decir si lo esperan o si va otra persona.' || coalesce(' Llame a ' || v_who || '.', '') end);
end $function$;

CREATE OR REPLACE FUNCTION private.patrol_record(p_id uuid, p_point uuid, p_method text, p_photo text, p_lat double precision, p_lng double precision, p_happened_at timestamp with time zone, p_device_id uuid, p_accuracy_m real, p_is_mocked boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  pp public.patrol_points%rowtype;
  v_site public.sites%rowtype;
  s public.patrol_settings%rowtype;
  r public.patrol_rounds%rowtype;
  v_try uuid;
  v_at timestamptz;
  v_late boolean;
  v_stale boolean;         -- entró tarde y no se pudo comprobar a qué hora fue
  v_dist real;
  v_pdist real;
  v_spot record;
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
  v_round uuid;
  v_total int;
  v_complete boolean;
  v_list text;
  v_cnt int;
  v_key uuid;
  v_text text;
begin
  select * into pp from public.patrol_points where id = p_point;
  select * into v_site from public.sites where id = pp.site_id;
  select * into s from public.patrol_settings where site_id = pp.site_id;
  v_validate := coalesce(s.gps_mode, 'validate') = 'validate';
  v_dist := private.photo_distance(v_site.lat, v_site.lng, p_lat, p_lng);
  -- R9: confirmado con GPS se mide al punto, con su radio. Puesto con el dedo en el mapa, a lo más cercano entre ese lugar y el centro del
  -- sitio, con el radio del sitio: nunca más estricto que sin lugar. Sin ninguno, al centro (lo de siempre).
  -- v_pdist queda solo si se midió contra el lugar del punto: es lo que se anota y lo que dice la alerta.
  select * into v_spot from private.patrol_point_spot(pp);
  v_pdist := private.photo_distance(v_spot.lat, v_spot.lng, p_lat, p_lng);
  if not v_spot.confirmed and v_dist <= v_pdist then v_pdist := null; end if;
  v_ref := coalesce(v_pdist, v_dist);
  v_limit := case when v_spot.confirmed and v_pdist is not null then pp.radius_m else v_site.radius_m end;
  -- Se descuenta la precisión del GPS (hasta 50 m): solo cuenta como "fuera" lo que de verdad está fuera.
  v_outside := v_ref is not null and v_ref - least(coalesce(p_accuracy_m, 0), 50) > v_limit;
  v_reject := v_outside and v_validate;
  select t.at, t.late, t.late and not t.sure into v_at, v_late, v_stale from private.note_hour(p_happened_at) t;
  v_hm := private.hora(v_site.company_id, v_at);

  -- Hora vieja sin comprobar o ubicación falsa: se guarda, pero no cuenta para ninguna ronda.
  if not v_stale and not v_mocked then
    select q.round_id, q.otro_puesto into v_round, v_other from private.patrol_round_for(pp.id, v_uid, v_at) q;
    select * into r from public.patrol_rounds where id = v_round and status in ('pending', 'missed') for update;
  end if;
  v_try := r.id;
  -- Con "Validar GPS", fuera del punto no cuenta (queda anotado contra la ronda que intentó).
  if v_reject then r := null; end if;

  insert into public.patrol_scans (id, company_id, site_id, round_id, attempt_round_id, point_id, guard_id, scanned_at,
                                   lat, lng, distance_m, point_distance_m, outside, offline, device_id, accuracy_m,
                                   is_mocked, time_review, method, photo_path)
  values (p_id, pp.company_id, pp.site_id, r.id, v_try, pp.id, v_uid, v_at, p_lat, p_lng, v_dist, v_pdist, v_outside,
          v_late, p_device_id, p_accuracy_m, p_is_mocked, v_stale, p_method, p_photo)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return jsonb_build_object('status', 'duplicate');
  end if;
  perform private.note_take('scan', p_id, pp.site_id, p_happened_at);

  if v_mocked then
    perform private.alert_open(
      p_kind => 'ronda_ubicacion_falsa', p_company_id => pp.company_id, p_site_id => pp.site_id, p_guard_id => v_uid,
      p_source => 'round', p_source_id => p_id, p_severity => 'red', p_title => 'Ronda escaneada con ubicación falsa',
      p_detail => pp.name || ' · el teléfono marcó la ubicación como simulada · ' || v_hm || ' · no cuenta para la ronda');
  elsif v_stale then
    perform private.alert_open(
      p_kind => 'ronda_hora_por_revisar', p_company_id => pp.company_id, p_site_id => pp.site_id, p_guard_id => v_uid,
      p_source => 'round', p_source_id => p_id, p_severity => 'orange', p_title => 'Escaneo de ronda con hora por revisar',
      p_detail => pp.name || ' · hora del teléfono: ' || private.hora(v_site.company_id, p_happened_at) || ', sin comprobar · no cuenta para la ronda hasta que alguien lo revise');
  elsif v_outside and v_validate then
    -- H3: UNA alerta por ronda (o por escaneo si no hubo ronda), con todos los puntos fuera.
    select count(*), string_agg(p.name || ' (' || round(coalesce(x.point_distance_m, x.distance_m))::int || ' m)', ', '
                                order by x.scanned_at)
      into v_cnt, v_list
      from public.patrol_scans x join public.patrol_points p on p.id = x.point_id
     where x.outside and x.round_id is null and ((v_try is not null and x.attempt_round_id = v_try) or x.id = p_id);
    v_key := case when v_try is null then p_id else md5(v_try::text || '|outside')::uuid end;
    v_text := case when v_cnt = 1 then '1 punto' else v_cnt || ' puntos' end || ' fuera del lugar: ' || v_list ||
            ' · límite ' || v_limit || ' m' || case when v_pdist is null then ' del sitio' when v_spot.confirmed then ' del punto' else ' de donde se puso en el mapa' end ||
            ' · no cuentan para la ronda · último ' || v_hm;
    perform private.alert_open(
      p_kind => 'ronda_fuera_del_sitio', p_company_id => pp.company_id, p_site_id => pp.site_id, p_guard_id => v_uid,
      p_source => 'round', p_source_id => v_key,
      p_severity => 'orange', p_title => 'Ronda escaneada fuera del sitio',
      p_detail => v_text);
    if not found then  -- la de esta ronda ya existe: su detalle dice todos los puntos que quedaron fuera
      update public.alerts set detail = v_text
       where source = 'round' and source_id = v_key
         and resolved_at is null and reviewed_at is null;
    end if;
  elsif v_validate and v_ref is null then
    perform private.alert_open(
      p_kind => 'ronda_sin_ubicacion', p_company_id => pp.company_id, p_site_id => pp.site_id, p_guard_id => v_uid,
      p_source => 'round', p_source_id => p_id, p_severity => 'yellow', p_title => 'Escaneo de ronda sin ubicación',
      p_detail => pp.name || ' · el teléfono no dio ubicación · ' || v_hm || ' · cuenta, pero queda por revisar');
  elsif v_validate and v_weak then
    perform private.alert_open(
      p_kind => 'ronda_ubicacion_imprecisa', p_company_id => pp.company_id, p_site_id => pp.site_id, p_guard_id => v_uid,
      p_source => 'round', p_source_id => p_id, p_severity => 'yellow', p_title => 'Escaneo de ronda con ubicación imprecisa',
      p_detail => pp.name || ' · precisión de ' || round(p_accuracy_m)::int || ' m: no es prueba de presencia · ' || v_hm);
  end if;

  if r.id is not null then
    select q.total, q.faltan, q.completa into v_total, v_missing, v_complete from private.patrol_round_left(r.id) q;
    v_scanned := v_total - v_missing;
    if v_complete then
      if r.status = 'pending' then
        v_done := true;
        update public.patrol_rounds
           set status = 'done', done_at = v_at, closed_at = coalesce(closed_at, now())
         where id = r.id;
      else
        -- La ronda ya estaba vencida: NO se cierra sola con la hora del teléfono.
        -- La alerta sigue abierta y queda anotada para que un supervisor o administrador decida.
        v_review := true;
        update public.alerts
           set detail = case when detail like '%por revisar%' then detail
                             else coalesce(detail || ' · ', '') || 'Escaneos completos recibidos ' || private.hora(alerts.company_id, now()) || ': por revisar' end
         where (id = r.alert_id or (source = 'round' and source_id in (r.id, md5(r.id::text || '|red')::uuid)))
           and resolved_at is null;
      end if;
    end if;
  end if;
  return jsonb_build_object('status', 'ok', 'point', pp.name, 'outside', v_outside, 'rejected', v_reject,
                            'distance_m', round(v_ref)::int, 'limit_m', v_limit,
                            'in_round', r.id is not null, 'scanned', v_scanned, 'missing', v_missing,
                            'done', v_done, 'review', v_review or v_stale, 'mocked', v_mocked,
                            'other_zone', v_other);
end $function$;

CREATE OR REPLACE FUNCTION public.photo_submit(p_task uuid, p_lat double precision DEFAULT NULL::double precision, p_lng double precision DEFAULT NULL::double precision, p_issue text DEFAULT NULL::text, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_device_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  t public.photo_tasks%rowtype;
  v_site public.sites%rowtype;
  v_point text;
  v_path text;
  v_at timestamptz;
  v_late boolean;
  v_sure boolean;          -- ¿se pudo comprobar a qué hora la tomó?
  v_issue text := nullif(btrim(coalesce(p_issue, '')), '');
  v_log uuid;
  v_dist real;
  v_far boolean;
begin
  perform private.module_require('fotos');
  select * into t from public.photo_tasks where id = p_task for update;
  if not found or not private.photo_guard_site(t.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if t.status = 'done' then
    return jsonb_build_object('status', 'done', 'late', t.done_at > t.expires_at);
  end if;
  v_path := t.company_id::text || '/' || t.site_id::text || '/' || t.id::text || '.jpg';
  if not exists (select 1 from storage.objects o where o.bucket_id = 'photo_reports' and o.name = v_path) then
    raise exception 'la foto no se ha subido' using errcode = '22023';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = t.site_id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;
  select * into v_site from public.sites where id = t.site_id;
  select name into v_point from public.photo_points where id = t.point_id;

  v_dist := private.photo_distance(v_site.lat, v_site.lng, p_lat, p_lng);
  v_far := v_dist is not null and v_dist > greatest(coalesce(v_site.radius_m, 100) * 2, 300);
  -- Todo reporte queda en la bitácora (reemplaza al grupo de WhatsApp); con novedad, la foto se conserva.
  v_log := gen_random_uuid();
  select h.at, h.late, h.sure into v_at, v_late, v_sure from private.note_take('photo', v_log, t.site_id, p_happened_at) h;
  insert into public.site_log (id, company_id, site_id, author_id, category, body, happened_at, offline, device_id)
  values (v_log, t.company_id, t.site_id, v_uid, case when v_issue is null then 'sin_novedad' else 'novedad' end,
          left('Reporte con foto · ' || v_point ||
               case when t.kind = 'request' then ' (' || coalesce(private.photo_asker(t.id), 'solicitud') || ')' else '' end ||
               case when v_issue is null then ' · sin novedad' else ': ' || v_issue end ||
               case when v_far then ' · tomada a ' || private.photo_dist_text(v_dist) || ' del sitio' else '' end, 2000),
          v_at, v_late, p_device_id);
  if v_far then
    perform private.alert_open(
      p_kind => 'foto_fuera_del_sitio', p_company_id => t.company_id, p_site_id => t.site_id, p_guard_id => v_uid,
      p_source => 'photo', p_source_id => md5(p_task::text || '|far')::uuid, p_severity => 'orange',
      p_title => 'Foto tomada fuera del sitio',
      p_detail => v_point || ' · a ' || private.photo_dist_text(v_dist) || ' del sitio (perímetro ' || coalesce(v_site.radius_m, 100) || ' m)');
  end if;

  update public.photo_tasks
     set status = 'done', done_at = v_at, done_by = v_uid, photo_path = v_path,
         photo_lat = p_lat, photo_lng = p_lng,
         photo_distance_m = v_dist,
         offline = v_late, device_id = p_device_id,
         log_id = coalesce(v_log, log_id), keep = keep or v_issue is not null,
         response_note = coalesce(left(v_issue, 500), response_note),
         closed_at = now()
   where id = p_task;

  -- Se tomó a tiempo pero llegó tarde por falta de señal: la alerta queda resuelta sola. Si no se pudo comprobar la hora, la decide una persona.
  if t.status = 'expired' and v_at <= t.expires_at and (v_sure or not v_late) then
    update public.alerts
       set reviewed_at = now(), review_outcome = 'justified',
           review_note = 'La foto se tomó a tiempo y llegó tarde (sin señal).'
     where source = 'photo' and source_id = p_task and reviewed_at is null;
  end if;
  return jsonb_build_object('status', 'done', 'late', v_at > t.expires_at);
end $function$;

CREATE OR REPLACE FUNCTION private.entry_insert(p_id uuid, p_site_id uuid, p_post_id uuid, p_data jsonb, p_happened_at timestamp with time zone, p_device_id uuid, p_uid uuid, p_gatekeeper_id uuid, p_session_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_site public.sites%rowtype;
  v_kind text;
  v_plate text;
  v_doc_kind text;
  v_doc text;
  v_name text;
  v_vc uuid;
  v_final_kind text;
  v_exc boolean := false;
  v_exc_by text;
  v_exc_reason text;
  v_need text;
  v_unit public.site_units%rowtype;
  v_vtype text;
  v_prev public.access_entries%rowtype;
  v_dest text;
  v_keeper text;
  v_at timestamptz;
  v_late boolean;
begin
  select * into v_site from public.sites where id = p_site_id;
  v_kind := coalesce(p_data ->> 'kind', 'vehicle');
  if v_kind not in ('vehicle', 'motorcycle', 'pedestrian') then
    raise exception 'tipo de ingreso inválido' using errcode = '22023';
  end if;
  v_plate := nullif(upper(regexp_replace(coalesce(p_data ->> 'plate', ''), '[^A-Za-z0-9]', '', 'g')), '');
  if v_kind <> 'pedestrian' and (v_plate is null or length(v_plate) < 4 or length(v_plate) > 10) then
    raise exception 'escribe la placa' using errcode = '22023';
  end if;
  v_doc_kind := nullif(p_data ->> 'doc_kind', '');
  if v_doc_kind is not null and v_doc_kind not in ('dpi', 'license', 'passport', 'other') then
    raise exception 'tipo de documento inválido' using errcode = '22023';
  end if;
  v_doc := nullif(upper(regexp_replace(coalesce(p_data ->> 'doc_number', ''), '[^A-Za-z0-9]', '', 'g')), '');
  v_name := left(private.norm_text(p_data ->> 'person_name'), 120);
  if v_kind = 'pedestrian' and v_name is null and v_doc is null then
    raise exception 'escribe el nombre o el documento de la persona' using errcode = '22023';
  end if;
  v_vc := private.try_uuid(p_data ->> 'visitor_company_id');
  if v_vc is not null and not exists (
       select 1 from public.visitor_companies vc where vc.id = v_vc and vc.company_id = v_site.company_id) then
    v_vc := null;
  end if;

  if private.try_uuid(p_data ->> 'repeat_of') is not null then
    select * into v_prev from public.access_entries
     where id = private.try_uuid(p_data ->> 'repeat_of') and site_id = p_site_id
       and plate is not distinct from v_plate and entered_at > now() - interval '365 days';
    if found then
      v_name := coalesce(v_name, v_prev.person_name);
      if v_doc is null then
        v_doc := v_prev.doc_number;
        v_doc_kind := v_prev.doc_kind;
      end if;
    end if;
  end if;

  if private.try_uuid(p_data ->> 'unit_id') is not null then
    select * into v_unit from public.site_units
     where id = private.try_uuid(p_data ->> 'unit_id') and site_id = p_site_id;
  end if;
  v_vtype := nullif(p_data ->> 'visit_type', '');
  if v_vtype is not null and v_vtype not in ('visit', 'supplier', 'delivery') then
    v_vtype := null;
  end if;
  v_dest := coalesce(v_unit.label, left(private.norm_text(p_data ->> 'destination'), 200));

  v_final_kind := case when v_doc is null then null else coalesce(v_doc_kind, 'other') end;
  if v_kind <> 'pedestrian' and v_site.vehicle_doc_rule <> 'any'
     and v_final_kind is distinct from v_site.vehicle_doc_rule then
    v_exc := true;
    v_need := case v_site.vehicle_doc_rule when 'license' then 'licencia' else 'DPI' end;
    v_exc_by := left(private.norm_text(p_data ->> 'exception_by'), 120);
    v_exc_reason := left(private.norm_text(p_data ->> 'exception_reason'), 300);
  end if;

  select t.at, t.late into v_at, v_late from private.note_take('entry', p_id, p_site_id, p_happened_at) t;
  insert into public.access_entries (id, company_id, site_id, post_id, kind, plate, person_name, doc_kind,
                                     doc_number, visitor_company_id, visitor_company_text, destination, notes,
                                     entered_at, entered_by, entry_device_id, entry_offline,
                                     doc_exception_by, doc_exception_reason, unit_id, visit_type, repeat_of,
                                     entry_gatekeeper_id, entry_gate_session_id)
  values (p_id, v_site.company_id, p_site_id, p_post_id, v_kind, v_plate, v_name,
          v_final_kind, left(v_doc, 30),
          v_vc, case when v_vc is null then left(private.norm_text(p_data ->> 'visitor_company_text'), 80) end,
          v_dest, left(private.norm_text(p_data ->> 'notes'), 500),
          v_at, p_uid, p_device_id, v_late,
          case when v_exc then coalesce(v_exc_by, 'Sin anotar') end,
          case when v_exc then coalesce(v_exc_reason, 'Sin anotar') end,
          v_unit.id, v_vtype, v_prev.id, p_gatekeeper_id, p_session_id);

  if v_exc then
    select k.full_name into v_keeper from public.gatekeepers k where k.id = p_gatekeeper_id;
    perform private.alert_open(
      p_kind => 'ingreso_con_excepcion', p_company_id => v_site.company_id, p_site_id => p_site_id, p_post_id => p_post_id,
      p_guard_id => p_uid, p_source => 'other', p_source_id => p_id, p_severity => 'orange',
      p_title => 'Ingreso sin ' || v_need || ' (excepción)',
      p_detail => left(case v_kind when 'motorcycle' then 'Moto ' else 'Vehículo ' end || coalesce(v_plate, '')
                 || coalesce(' · ' || v_name, '')
                 || ' · entró con ' || case v_final_kind when 'dpi' then 'DPI' when 'license' then 'licencia'
                                                         when 'passport' then 'pasaporte' when 'other' then 'otro documento'
                                                         else 'ningún documento' end
                 || '. Autorizó: ' || coalesce(v_exc_by, 'sin anotar')
                 || '. Motivo: ' || coalesce(v_exc_reason, 'sin anotar') || '.'
                 || coalesce(' Portero: ' || v_keeper || '.', ''), 500),
      p_repeat_fails => true);
  end if;
  perform private.entry_apply_pass(p_id, p_data);
  return p_id;
end $function$;

CREATE OR REPLACE FUNCTION public.gate_register_exit(p_id uuid, p_session_id uuid, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  d public.devices%rowtype;
  v public.access_entries%rowtype;
  v_keeper uuid;
  v_at timestamptz;
  v_late boolean;
begin
  d := private.gate_device();
  if d.id is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  select * into v from public.access_entries where id = p_id for update;
  if not found or v.site_id <> d.site_id then
    raise exception 'ingreso no encontrado' using errcode = '22023';
  end if;
  if v.status = 'exited' then return; end if;
  select gs.gatekeeper_id into v_keeper from public.gate_sessions gs
   where gs.id = p_session_id and gs.device_id = d.id;
  if v_keeper is null then
    raise exception 'elige el portero antes de registrar' using errcode = '22023';
  end if;
  select t.at, t.late into v_at, v_late from private.note_take('exit', p_id, v.site_id, p_happened_at) t;
  update public.access_entries
     set status = 'exited',
         exited_at = greatest(v_at, v.entered_at),
         exited_by = null, exit_device_id = d.id, exit_offline = v_late,
         exit_gatekeeper_id = v_keeper, updated_at = now()
   where id = p_id;
end $function$;

CREATE OR REPLACE FUNCTION public.register_exit(p_id uuid, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_device_id uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v public.access_entries%rowtype;
  v_at timestamptz;
  v_late boolean;
begin
  select * into v from public.access_entries where id = p_id for update;
  if not found then
    raise exception 'ingreso no encontrado' using errcode = '22023';
  end if;
  if not coalesce(
       private.is_admin_of(v.company_id)
       or (private.user_role() = 'supervisor' and private.sees_site(v.site_id))
       or (private.user_role() = 'guard' and exists (
             select 1 from public.guard_sites gs where gs.site_id = v.site_id and gs.guard_id = v_uid and gs.active)),
       false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v.status = 'exited' then
    return;                               -- ya tenía salida: no se cambia
  end if;
  select t.at, t.late into v_at, v_late from private.note_take('exit', p_id, v.site_id, p_happened_at) t;
  update public.access_entries
     set status = 'exited',
         exited_at = greatest(v_at, v.entered_at),
         exited_by = v_uid, exit_device_id = p_device_id, exit_offline = v_late,
         updated_at = now()
   where id = p_id;
end $function$;

CREATE OR REPLACE FUNCTION public.add_log_entry(p_id uuid, p_site_id uuid, p_post_id uuid, p_category text, p_body text, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_device_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  v_site public.sites%rowtype;
  v_old public.site_log%rowtype;
  v_body text := nullif(btrim(coalesce(p_body, '')), '');
  v_at timestamptz;
  v_late boolean;
begin
  if p_id is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  select * into v_old from public.site_log where id = p_id;
  if found then
    if v_old.author_id is distinct from v_uid then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    return p_id;
  end if;
  select * into v_site from public.sites where id = p_site_id and active;
  if not found or not coalesce(
       (v_role = 'guard' and exists (select 1 from public.guard_sites gs
                                     where gs.site_id = p_site_id and gs.guard_id = v_uid and gs.active))
       or (v_role = 'supervisor' and private.sees_site(p_site_id)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_category is null or p_category not in ('sin_novedad', 'novedad', 'incidente', 'mantenimiento', 'visita_supervisor') then
    raise exception 'tipo de novedad inválido' using errcode = '22023';
  end if;
  if p_category in ('novedad', 'incidente', 'mantenimiento') and v_body is null then
    raise exception 'escribe qué pasó' using errcode = '22023';
  end if;
  if p_post_id is not null and not exists (
       select 1 from public.site_posts p where p.id = p_post_id and p.site_id = p_site_id) then
    raise exception 'puesto inválido' using errcode = '22023';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = p_site_id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;

  select t.at, t.late into v_at, v_late from private.note_take('log', p_id, p_site_id, p_happened_at) t;
  insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at, offline, device_id)
  values (p_id, v_site.company_id, p_site_id, p_post_id, v_uid, p_category, left(v_body, 2000),
          v_at, v_late, p_device_id);

  if p_category = 'incidente' then
    perform private.alert_open(
      p_kind => 'incidente', p_company_id => v_site.company_id, p_site_id => p_site_id, p_post_id => p_post_id,
      p_guard_id => case when v_role = 'guard' then v_uid end, p_source => 'other', p_source_id => p_id, p_severity => 'orange',
      p_title => 'Incidente reportado', p_detail => left(v_body, 500), p_repeat_fails => true);
  end if;
  return p_id;
end $function$;

CREATE OR REPLACE FUNCTION public.submit_incident_report(p_id uuid, p_site_id uuid, p_panic_id uuid, p_data jsonb, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_site public.sites%rowtype;
  v_post uuid;
  v_what text := left(private.norm_text(p_data ->> 'what'), 2000);
  v_who text := left(private.norm_text(p_data ->> 'who'), 300);
  v_case text := left(private.norm_text(p_data ->> 'case_number'), 60);
  v_inj boolean := (p_data ->> 'injured')::boolean;
  v_shots boolean := (p_data ->> 'shots')::boolean;
  v_pol boolean := (p_data ->> 'police_came')::boolean;
  v_panic uuid := p_panic_id;
  v_body text;
  v_red boolean;
  v_case_row public.alerts%rowtype;  -- el caso al que pertenece este informe
  u uuid;
  v_log uuid := gen_random_uuid();
  v_at timestamptz;
  v_late boolean;
begin
  if p_id is null or jsonb_typeof(coalesce(p_data, 'null'::jsonb)) <> 'object' then
    raise exception 'datos inválidos' using errcode = '22023';
  end if;
  if exists (select 1 from public.incident_reports where id = p_id) then
    if not exists (select 1 from public.incident_reports where id = p_id and guard_id = v_uid) then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    return p_id;
  end if;
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select s.* into v_site from public.sites s
    join public.guard_sites gs on gs.site_id = s.id
   where s.id = p_site_id and s.active and gs.guard_id = v_uid and gs.active;
  if not found then
    raise exception 'guarda no asignado a este sitio' using errcode = '42501';
  end if;
  if v_what is null or length(v_what) < 3 then
    raise exception 'cuente qué pasó' using errcode = '22023';
  end if;
  if v_panic is not null and not exists (
       select 1 from public.panic_events pe where pe.id = v_panic and pe.sender_id = v_uid and pe.site_id = p_site_id) then
    v_panic := null;
  end if;
  if v_panic is not null then
    select * into v_case_row from public.alerts where source = 'panic' and source_id = v_panic;
  end if;
  -- Un solo número por incidente: sin pánico indicado, el informe va al pánico ABIERTO de este sitio
  -- (el del propio guarda primero), no a una tarjeta nueva.
  if v_case_row.id is null then
    select a.* into v_case_row from public.alerts a
     where a.site_id = p_site_id and a.source = 'panic' and a.case_state <> 'closed'
       and a.resolved_at is null and a.reviewed_at is null
       and a.created_at > now() - interval '24 hours'
     order by (a.guard_id = v_uid) desc nulls last, a.created_at desc
     limit 1;
    if v_case_row.id is not null and v_panic is null and exists (
         select 1 from public.panic_events pe
          where pe.id = v_case_row.source_id and pe.sender_id = v_uid
            and not exists (select 1 from public.incident_reports ir where ir.panic_event_id = pe.id)) then
      v_panic := v_case_row.source_id;  -- era su propio pánico sin informe: se le quita lo pendiente
    end if;
  end if;
  if v_case_row.id is null then
    -- Sin caso abierto: el pánico propio más reciente (12 h), aunque ya esté cerrado. Mismo número, sin reabrir.
    select a.* into v_case_row from public.alerts a
     where a.site_id = p_site_id and a.source = 'panic' and a.guard_id = v_uid
       and a.created_at > now() - interval '12 hours'
     order by a.created_at desc limit 1;
  end if;
  if v_panic is not null and exists (select 1 from public.incident_reports where panic_event_id = v_panic) then
    v_panic := null;  -- ya tenía informe: este queda como otro informe del mismo caso
  end if;
  select pe.post_id into v_post from public.panic_events pe where pe.id = v_panic;

  select t.at, t.late into v_at, v_late from private.note_take('incident', v_log, p_site_id, p_happened_at) t;
  insert into public.incident_reports (id, company_id, site_id, post_id, guard_id, panic_event_id, what, injured, shots,
                                       who, police_came, case_number, happened_at, offline)
  values (p_id, v_site.company_id, p_site_id, v_post, v_uid, v_panic, v_what, v_inj, v_shots, v_who, v_pol, v_case,
          v_at, v_late);

  v_body := left('Informe del guarda' || case when v_case_row.id is not null then coalesce(' (caso' || nullif(private.case_ref(v_case_row.case_no), '') || ')', '') else '' end
    || ': ' || v_what
    || case when v_inj then ' · HAY HERIDOS' when v_inj is false then ' · sin heridos' else '' end
    || case when v_shots then ' · hubo disparos o armas' else '' end
    || coalesce(' · Quién: ' || v_who, '')
    || case when v_pol then ' · llegó la PNC' when v_pol is false then ' · no llegó la PNC' else '' end
    || coalesce(' · Denuncia/caso: ' || v_case, ''), 2000);
  insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at, offline)
  values (v_log, v_site.company_id, p_site_id, v_post, v_uid, 'incidente', v_body,
          v_at, v_late);

  v_red := coalesce(v_inj, false) or coalesce(v_shots, false);
  if v_case_row.id is not null then
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (v_case_row.company_id, v_case_row.id, p_site_id, v_uid,
            (select full_name from public.profiles where id = v_uid), 'guard', 'timeline', left(v_body, 600));
    if v_case_row.case_state <> 'closed' and v_case_row.resolved_at is null and v_case_row.reviewed_at is null then
      -- Caso abierto: el informe se adjunta aquí. Si trae heridos o armas, el MISMO caso sube a rojo.
      if v_red and v_case_row.severity <> 'red' then
        perform private.alert_fact(v_case_row.id, v_case_row.kind, v_case_row.title, p_severity => 'red');
      end if;
    elsif v_red then
      -- Caso ya cerrado: NO se reabre ni nace otro número (el historial es uno solo). Pero heridos o armas son
      -- información nueva y grave: se avisa de inmediato a quien atiende las alertas del sitio.
      begin
        for u in select * from private.alert_first_people(v_case_row) loop
          if u is distinct from v_uid then
            perform private.push_enqueue(
              u, v_site.company_id, 'alert',
              '🔴 Informe del guarda con heridos o armas',
              v_site.name || ' · caso' || private.case_ref(v_case_row.case_no) || ' (cerrado): ' || left(v_what, 200),
              'report:' || p_id::text || ':' || u::text,
              jsonb_build_object('site_id', p_site_id, 'alert_id', v_case_row.id),
              interval '6 hours');
          end if;
        end loop;
      exception when others then
        raise warning 'informe del guarda: %', sqlerrm;
      end;
    end if;
    return p_id;
  end if;
  perform private.alert_open(
    p_kind => 'informe_del_guarda', p_company_id => v_site.company_id, p_site_id => p_site_id, p_post_id => v_post,
    p_guard_id => v_uid, p_source => 'other', p_source_id => p_id, p_severity => case when v_red then 'red' else 'orange' end,
    p_title => case when v_red then 'Informe del guarda: heridos o armas' else 'Informe del guarda' end,
    p_detail => left(v_body, 500));
  return p_id;
end $function$;

CREATE OR REPLACE FUNCTION public.photo_cannot_leave(p_task uuid, p_note text DEFAULT NULL::text, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  t public.photo_tasks%rowtype;
  v_point text;
  v_at timestamptz;
  v_late boolean;
begin
  perform private.module_require('fotos');
  select * into t from public.photo_tasks where id = p_task for update;
  if not found or not private.photo_guard_site(t.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if t.status in ('cannot_leave', 'done') then
    return jsonb_build_object('status', t.status);
  end if;
  if t.status <> 'pending' then
    raise exception 'este aviso ya se cerró' using errcode = '22023';
  end if;
  select h.at, h.late into v_at, v_late from private.note_take('photo_cannot', p_task, t.site_id, p_happened_at) h;
  update public.photo_tasks
     set status = 'cannot_leave', done_by = v_uid, done_at = v_at,
         response_note = coalesce(left(nullif(btrim(coalesce(p_note, '')), ''), 500), 'No puedo salir ahora (solo en garita)'),
         offline = v_late, closed_at = now()
   where id = p_task;
  select name into v_point from public.photo_points where id = t.point_id;
  if t.kind = 'scheduled' then
    perform private.alert_open(
      p_kind => 'foto_no_pudo_salir', p_company_id => t.company_id, p_site_id => t.site_id, p_guard_id => v_uid,
      p_source => 'photo', p_source_id => p_task, p_severity => 'yellow', p_title => 'No pudo salir a tomar la foto',
      p_detail => v_point || coalesce(' · ' || nullif(btrim(coalesce(p_note, '')), ''), ''));
  end if;
  return jsonb_build_object('status', 'cannot_leave');
end $function$;

CREATE OR REPLACE FUNCTION public.guard_return_answer(p_alert uuid, p_reason text, p_note text DEFAULT NULL::text, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  r public.alert_returns%rowtype;
  v_note text := nullif(left(trim(coalesce(p_note, '')), 300), '');
  v_name text;
begin
  if v_uid is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  if p_reason is null or p_reason not in ('apagado', 'sin_bateria', 'sin_cobertura', 'otro') then
    raise exception 'motivo no válido' using errcode = '22023';
  end if;
  if p_reason = 'otro' and coalesce(length(v_note), 0) < 3 then
    raise exception 'escriba qué pasó' using errcode = '22023';
  end if;
  select * into r from public.alert_returns where alert_id = p_alert and guard_id = v_uid and superseded_at is null for update;
  if r.id is null then return jsonb_build_object('ok', true, 'gone', true); end if;
  if r.guard_answered_at is not null then return jsonb_build_object('ok', true, 'already', true); end if;
  update public.alert_returns
     set guard_reason = p_reason, guard_note = v_note,
         guard_answered_at = (select t.at from private.note_take('return_answer', p_alert, r.site_id, p_happened_at) t)
   where id = r.id;
  select p.full_name into v_name from public.profiles p where p.id = v_uid;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (r.company_id, r.alert_id, r.site_id, v_uid, v_name, 'guard', 'text',
          'Qué pasó: ' || private.return_label(p_reason) || coalesce('. ' || v_note, '') || '.');
  return jsonb_build_object('ok', true, 'verdict', private.alert_return_settle(p_alert));
end $function$;

CREATE OR REPLACE FUNCTION public.record_location_evidence(p_id uuid, p_kind text, p_ref_id uuid, p_site_id uuid, p_lat double precision, p_lng double precision, p_accuracy_m real, p_is_mocked boolean, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_role text := private.user_role()::text;
  v_company uuid := private.user_company();
  v_site uuid;
  v_at timestamptz;
  v_n int;
begin
  if v_uid is null or v_company is null or v_role not in ('guard', 'supervisor', 'company_admin') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_id is null or p_kind is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  if p_lat is not null and (p_lat not between -90 and 90 or p_lng is null or p_lng not between -180 and 180) then
    p_lat := null; p_lng := null;
  end if;
  select s.id into v_site from public.sites s where s.id = p_site_id and s.company_id = v_company;
  -- Sin sitio explícito (llegadas del supervisor): se toma del turno, la alerta o el pánico al que acompaña.
  if v_site is null and p_ref_id is not null then
    v_site := coalesce((select sh.site_id from public.shifts sh where sh.id = p_ref_id and sh.company_id = v_company),
                       (select a.site_id from public.alerts a where a.id = p_ref_id and a.company_id = v_company),
                       (select pe.site_id from public.panic_events pe where pe.id = p_ref_id and pe.company_id = v_company));
  end if;
  select t.at into v_at from private.note_hour(p_happened_at) t;
  insert into public.location_evidence (id, company_id, site_id, user_id, kind, ref_id, lat, lng, accuracy_m, is_mocked, happened_at)
  values (p_id, v_company, v_site, v_uid,
          case when p_kind in ('entry', 'exit', 'panic', 'photo', 'arrival', 'verification', 'log', 'incident', 'report', 'handover') then p_kind else 'other' end,
          p_ref_id, p_lat, p_lng, p_accuracy_m, p_is_mocked, v_at)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then return false; end if;
  perform private.note_take('evidence', p_id, v_site, p_happened_at);
  perform private.location_flag(v_company, v_site, v_uid, v_role, p_kind, p_accuracy_m, p_is_mocked, v_at);
  return true;
end $function$;

CREATE OR REPLACE FUNCTION public.report_op_saved(p_id uuid, p_saved_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v public.alerts%rowtype;
begin
  select a.* into v from public.alerts a
   where a.source = 'other' and a.source_id = private.op_retry_key(p_id) and a.guard_id = (select auth.uid()) and private.relief_case_open(a);
  if not found then return false; end if;
  update public.alerts a
     set reviewed_at = now(), review_outcome = 'justified',
         review_note = 'Se guardó a las ' || private.hora(a.company_id, (select t.at from private.note_take('op_saved', p_id, v.site_id, p_saved_at) t)) || '. No se perdió.'
   where a.id = v.id and private.relief_case_open(a);
  return found;
end $function$;


-- ───────────────────────── 4. Las que solo preguntan la hora: latido, recorrido y pánico ─────────────────────────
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
  v_late boolean;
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
  -- Quien acaba de hablar está vivo ahora: una hora que no se pudo comprobar vale la de entrada.
  select t.decides_at, t.late into v_at, v_late from private.note_hour(p_at) t;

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
    v_ans := private.beat_settle(p_id, true, v_late);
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

CREATE OR REPLACE FUNCTION private.cover_beat_store(p_user uuid, p_at timestamp with time zone, p_lat double precision, p_lng double precision, p_accuracy_m real, p_is_mocked boolean, p_by_phone boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_s public.sites%rowtype;
  v_at timestamptz;
  v_late boolean;
  v_arrived boolean;
  v_dist real;
  v_inside boolean;
  k record;
begin
  select t.decides_at, t.late into v_at, v_late from private.note_hour(p_at) t;
  -- Llegar cambia quién cubre: los candados de una vez y antes de escribir nada (private.cover_arrive_lock).
  perform private.cover_arrive_lock(p_user, null);
  v_arrived := p_at is not null and private.cover_auto_arrive(p_user, v_at, p_lat, p_lng, p_accuracy_m, p_is_mocked, p_by_phone, v_late);
  select s.* into v_s from private.my_covers(p_user) c join public.sites s on s.id = c.site_id
   where c.arrived_at is not null order by c.arrived_at desc limit 1;
  if p_at is null or not found then
    -- stored = "este latido cuenta": al que va en camino el teléfono no debe callarlo.
    return case when p_at is not null and exists (select 1 from private.cover_on_way(p_user))
                then jsonb_build_object('ok', true, 'stored', true, 'on_post', true, 'on_way', true, 'missing', '[]'::jsonb)
                else jsonb_build_object('ok', true, 'stored', false, 'off_turn', true, 'on_post', false) end;
  end if;
  v_dist := private.photo_distance(p_lat, p_lng, v_s.lat, v_s.lng);
  v_inside := private.fix_inside(v_dist, v_s.radius_m, p_accuracy_m, p_is_mocked);
  perform private.location_flag(v_s.company_id, v_s.id, p_user, 'supervisor', 'cubriendo', p_accuracy_m, p_is_mocked, v_at);
  if v_inside is false and not (select l.enabled from private.presence_rule('outside', v_s.id) l) then v_inside := null; end if;
  -- El teléfono se identificó, aunque no traiga ubicación: desde ahora su silencio cuenta.
  if p_by_phone then
    update private.cover_presence f set by_phone = true where f.user_id = p_user and f.site_id = v_s.id and not f.by_phone;
  end if;
  -- Sin una ubicación que pruebe algo no se guarda: el silencio se cuenta desde la última buena. En un sitio sin GPS la señal del
  -- teléfono es lo único que hay: mientras llegue, sigue ahí.
  if v_inside is null and private.site_without_gps(v_s.id) then
    update private.cover_presence f set last_fix_at = v_at, happened_at = v_at
     where f.user_id = p_user and f.site_id = v_s.id and f.happened_at <= v_at;
  elsif v_inside is not null then
    perform private.cover_presence_set(p_user, v_s.id, v_at, v_inside, v_dist, p_by_phone);
    if v_inside then
      -- Había salido y volvió: el puesto ya no está solo.
      for k in select c.event_id from private.my_covers(p_user) c where c.arrived_at is not null and c.site_id = v_s.id loop
        perform private.cover_fills_post(k.event_id);
      end loop;
    end if;
  end if;
  return jsonb_build_object('ok', true, 'stored', true, 'on_post', true, 'inside', v_inside, 'arrived', v_arrived, 'missing', '[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION private.track_store(p_guard uuid, p_phone uuid, p_reads jsonb, p_sent timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
        select x.at, x.sure into e from private.note_hour(r.at, jsonb_strip_nulls(jsonb_build_object('age_s', r.age_s, 'good_at', r.good_at, 'sent', p_sent))) x;
        -- Una lectura sin hora comprobada no dice dónde estaba a esa hora, y la muy vieja ya no se guarda.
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
end $function$;

CREATE OR REPLACE FUNCTION private.panic_create(p_uid uuid, p_role app_role, p_site sites, p_post_id uuid, p_id uuid, p_lat double precision, p_lng double precision, p_happened_at timestamp with time zone, p_late_reason text, p_via text DEFAULT 'sesion'::text, p_accuracy_m real DEFAULT NULL::real, p_pos_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_prof public.profiles%rowtype;
  v_name text;
  v_new uuid;
  v_route boolean := p_role in ('supervisor', 'company_admin');
  v_off boolean := p_role = 'guard' and p_site.id is null;
  v_company uuid;
  v_site uuid;
  v_site_name text;
  v_has_pos boolean;
  v_pos_lat double precision;
  v_pos_lng double precision;
  v_pos_acc real;
  v_pos_at timestamptz;
  v_pos_old boolean := false;
  e public.panic_events%rowtype;
  v_said timestamptz;      -- la hora que dijo su teléfono: se comprobara o no, nunca cambia si suena ni a quién
  v_late boolean;
begin
  select t.said, t.late into v_said, v_late from private.note_hour(p_happened_at) t;
  -- Presionado mientras la cuenta estaba desactivada: rechazado siempre, aunque hoy esté activa.
  if p_happened_at is not null and private.account_was_off_at(p_uid, v_said) then
    raise exception 'Este pánico se presionó cuando la cuenta estaba desactivada; no se envió.' using errcode = '22023';
  end if;
  select * into v_prof from public.profiles where id = p_uid;
  v_name := v_prof.full_name;
  if v_route or v_off then
    -- Va por la persona. Si una app anterior mandó un sitio o un puesto, no cuenta.
    v_company := v_prof.company_id;
    p_post_id := null;
  else
    v_company := p_site.company_id;
    v_site := p_site.id;
    v_site_name := p_site.name;
    if p_post_id is not null and not exists (
         select 1 from public.site_posts p where p.id = p_post_id and p.site_id = v_site) then
      p_post_id := null;
    end if;
  end if;
  if v_company is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_has_pos := (v_route or v_off) and p_lat between -90 and 90 and p_lng between -180 and 180;
  if v_has_pos then
    v_pos_lat := p_lat; v_pos_lng := p_lng;
    v_pos_acc := case when p_accuracy_m >= 0 then p_accuracy_m end;
    v_pos_at := case when p_pos_at is null then v_said else (select t.said from private.note_hour(p_pos_at) t) end;
  elsif v_off then
    -- Sin GPS al apretar: lo último que dijo su teléfono, con su hora (puede ser de hace rato; la pantalla lo dice).
    select gp.lat, gp.lng, gp.accuracy_m, gp.happened_at into v_pos_lat, v_pos_lng, v_pos_acc, v_pos_at
      from public.guard_presence gp
     where gp.guard_id = p_uid and gp.lat is not null and gp.lng is not null
     order by gp.happened_at desc limit 1;
    v_pos_old := found;
  end if;

  -- ── Primer tiempo ──
  -- El mismo pánico puede llegar dos veces a la vez (carril del teléfono y cola de la app, o un reintento que
  -- se cruzó con la respuesta): el segundo no es un error, es "ya estaba".
  insert into public.panic_events (id, company_id, site_id, post_id, sender_id, sender_role, sender_name,
                                   sender_phone, lat, lng, happened_at, offline, late_reason, via,
                                   escalated_at, pos_lat, pos_lng, pos_accuracy_m, pos_at)
  values (p_id, v_company, v_site, p_post_id, p_uid, p_role, v_name, v_prof.phone,
          p_lat, p_lng, v_said, v_late,
          coalesce(p_late_reason, case when v_late then 'atraso' end), coalesce(p_via, 'sesion'),
          case when v_route then now() end,
          v_pos_lat, v_pos_lng, v_pos_acc, v_pos_at)
  on conflict (id) do nothing
  returning id into v_new;
  if v_new is null then
    if exists (select 1 from public.panic_events where id = p_id and sender_id = p_uid) then
      -- Un reintento contesta al instante; si le falta algo, vuelve a disparar el segundo tiempo (aparte).
      perform private.panic_finish_kick(p_id, true);
      return p_id;
    end if;
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  insert into private.panic_todo (event_id) values (p_id) on conflict (event_id) do nothing;
  select * into e from public.panic_events where id = p_id;

  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_company, p_uid, 'panic_triggered', p_uid,
          p_id::text || case when p_late_reason = 'sesion_cerrada' then ' (llave de pánico, sin sesión)'
                             when p_via = 'llave' then ' (carril propio del teléfono)'
                             when v_route then ' (en ruta)' else '' end
                     || case when v_off then ' (no está de turno, sin sitio)' else '' end);

  -- El segundo tiempo (compañeros y, si hace falta, el número) va en otra transacción, cuando esta se confirme.
  perform private.panic_finish_kick(p_id);

  -- La alerta va de última: su número toma el candado de la numeración (sin esperar; si está ocupado, nace sin
  -- número y se lo pone el segundo tiempo) y así lo retiene solo hasta confirmar, que es enseguida.
  perform private.alert_open(
    p_kind => 'panic', p_company_id => v_company, p_site_id => v_site, p_post_id => p_post_id,
    p_guard_id => case when p_role = 'guard' then p_uid end, p_source => 'panic', p_source_id => p_id, p_severity => 'red',
    p_title => 'PÁNICO',
    p_detail => case when v_route
               then private.panic_title(e) || ', en ruta (no está en un sitio).'
                    || case when v_has_pos then '' else ' Sin ubicación al apretar.' end
               when v_off
               then private.panic_title(e) || ' (no tiene ningún sitio asignado).'
                    || case when v_has_pos then ''
                            when v_pos_old then ' Sin ubicación al apretar: se muestra la última que mandó su teléfono ('
                                                || private.hora(v_company, v_pos_at) || ').'
                            else ' Sin ubicación: llámelo.' end
               else v_name || ' presionó el botón de pánico en ' || v_site_name end
          || case when p_late_reason = 'sesion_cerrada' then '. Llegó sin sesión: su teléfono tenía la sesión cerrada.' else '' end,
    p_repeat_fails => true);
  return p_id;
end $function$;

CREATE OR REPLACE FUNCTION private.panic_sms_note(p_id uuid, p_sender uuid, p_confirmed integer, p_total integer, p_at timestamp with time zone, p_sending integer, p_missing integer, p_unknown integer, p_rev integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_total is null or p_confirmed is null or p_total not between 0 and 500 or p_confirmed not between 0 and p_total
     or coalesce(p_sending, 0) not between 0 and 500 or coalesce(p_missing, 0) not between 0 and 500
     or coalesce(p_unknown, 0) not between 0 and 500
     or p_total + coalesce(p_sending, 0) + coalesce(p_missing, 0) + coalesce(p_unknown, 0) = 0 or p_rev < 0 then
    raise exception 'parámetros inválidos' using errcode = '22023';
  end if;
  if not exists (select 1 from public.panic_events e where e.id = p_id and e.sender_id = p_sender) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- Con orden: manda la última cuenta, entera. Sin orden (APK anterior): lo último que dijo, sin perder confirmados (un
  -- "sí" de la red vale siempre). Sin cambio no se escribe: no refresca las pantallas de todos por nada.
  update public.panic_events e
     set sms_total = case when p_rev is null then greatest(p_total, e.sms_confirmed) else p_total end,
         sms_confirmed = case when p_rev is null then greatest(p_confirmed, e.sms_confirmed) else p_confirmed end,
         sms_sending = p_sending,
         sms_missing = p_missing,
         sms_unknown = p_unknown,
         sms_rev = p_rev,
         sms_told_at = now(),
         sms_at = coalesce(e.sms_at, case when p_confirmed > 0 then (select t.at from private.note_hour(p_at) t) end)
   where e.id = p_id
     and case when p_rev is null
              then e.sms_rev is null
                   and (e.sms_total, e.sms_confirmed) is distinct from
                       (greatest(p_total, e.sms_confirmed), greatest(p_confirmed, e.sms_confirmed))
              else e.sms_rev is null or p_rev > e.sms_rev end;
end $function$;

CREATE OR REPLACE FUNCTION private.panic_position_set(p_id uuid, p_lat double precision, p_lng double precision, p_accuracy_m real, p_at timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_sender uuid;
  v_at timestamptz := (select t.said from private.note_hour(p_at) t);
  v_open boolean;
  v_n int;
begin
  -- La posición es de la PERSONA, no de un SOS: vale para todos sus SOS en ruta que sigan abiertos (si apretó dos
  -- veces, quien atiende el primero no se queda con una posición vieja). Se bloquean en orden para que dos
  -- posiciones a la vez no se estorben.
  select e.sender_id into v_sender from public.panic_events e where e.id = p_id and e.site_id is null;
  perform 1 from public.panic_events e
    where e.sender_id = v_sender and e.site_id is null and e.closed_at is null and e.help_arrived_at is null
    order by e.id for update;
  -- "Sigue abierto" (y por eso el teléfono sigue mandando): alguno de sus SOS en ruta sin cerrar, sin ayuda al lado
  -- y con menos de 12 horas. El tope de 12 h vive aquí; el del teléfono es solo para no gastar batería.
  select count(*) into v_n from public.panic_events e
    where e.sender_id = v_sender and e.site_id is null and e.closed_at is null and e.help_arrived_at is null
      and e.created_at > now() - interval '12 hours';
  v_open := v_sender is not null and v_n > 0;
  if not v_open then
    return jsonb_build_object('open', false, 'stored', false);
  end if;
  if p_lat is null or p_lng is null or p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    return jsonb_build_object('open', true, 'stored', false);
  end if;
  update public.panic_events e
     set pos_lat = p_lat, pos_lng = p_lng, pos_at = v_at,
         pos_accuracy_m = case when p_accuracy_m >= 0 then least(p_accuracy_m, 100000::real) end
   where e.sender_id = v_sender and e.site_id is null and e.closed_at is null and e.help_arrived_at is null
     and e.created_at > now() - interval '12 hours'
     and (e.pos_at is null or v_at > e.pos_at);
  get diagnostics v_n = row_count;
  return jsonb_build_object('open', true, 'stored', v_n > 0);
end $function$;


-- ───────────────────────── 5. Las tres que tenían su copia ─────────────────────────
CREATE FUNCTION private.cover_auto_arrive(p_user uuid, p_at timestamp with time zone, p_lat double precision, p_lng double precision, p_accuracy_m real, p_is_mocked boolean, p_by_phone boolean, p_late boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  k record;
begin
  -- Un latido que entró tarde no dice que llegó ahora.
  if p_at is null or p_late then return false; end if;
  for k in
    select distinct on (w.site_id) w.event_id, w.shift_id, w.since, private.photo_distance(p_lat, p_lng, s.lat, s.lng) as dist, s.radius_m
      from private.cover_on_way(p_user) w join public.sites s on s.id = w.site_id
     order by w.site_id, w.since desc
  loop
    if p_at >= k.since and private.fix_inside(k.dist, k.radius_m, p_accuracy_m, p_is_mocked) then
      -- (PR 213) Solo "llegó" si de verdad quedó marcado: si en ese instante lo cambiaron por otra persona, no llegó
      -- (private.cover_arrive_do lo decide con el candado) y el latido sigue como si nada.
      if private.cover_arrive_do(p_user, k.shift_id, k.event_id, k.dist, true, p_by_phone) then
        return true;
      end if;
    end if;
  end loop;
  return false;
end $function$;

CREATE FUNCTION private.beat_settle(p_id uuid, p_live boolean, p_late boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
      perform private.cover_auto_arrive(b.guard_id, b.happened_at, gp.lat, gp.lng, b.accuracy_m, b.is_mocked, false, p_late);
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
end $function$;

CREATE OR REPLACE FUNCTION private.shift_apply(p_shift uuid, p_event text, p_via text, p_at timestamp with time zone, p_actor uuid DEFAULT NULL::uuid, p_reason text DEFAULT NULL::text, p_outcome text DEFAULT NULL::text, p_source uuid DEFAULT NULL::uuid, p_guard uuid DEFAULT NULL::uuid, p_site uuid DEFAULT NULL::uuid, p_actor_name text DEFAULT NULL::text, p_actor_role text DEFAULT NULL::text, p_decision text DEFAULT NULL::text, p_ref uuid DEFAULT NULL::uuid, p_covered_by uuid DEFAULT NULL::uuid, p_covered_name text DEFAULT NULL::text, p_cover_from timestamp with time zone DEFAULT NULL::timestamp with time zone, p_cover_kind text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  sh public.shifts%rowtype;
  v_guard uuid := p_guard;
  v_site uuid := p_site;
  v_company uuid;
  v_state text;
  v_name text := p_actor_name;
  v_role text := p_actor_role;
  v_id uuid;
  v_at timestamptz := coalesce(p_at, now());
begin
  if p_shift is not null then
    select * into sh from public.shifts where id = p_shift;
    v_guard := coalesce(sh.guard_id, v_guard);
    v_site := coalesce(sh.site_id, v_site);
    v_company := sh.company_id;
  end if;
  if v_company is null and v_site is not null then
    select company_id into v_company from public.sites where id = v_site;
  end if;
  if v_company is null then
    raise exception 'turno sin sitio' using errcode = '22023';
  end if;

  -- Transiciones que las personas piden a mano: la base las valida.
  if p_shift is not null and (p_via = 'manual' or p_event in ('late_seen', 'absence_closed', 'covered', 'clock_review')) then
    v_state := private.shift_state(p_shift) ->> 'state';
    if p_event = 'arrival' and p_via = 'manual' and v_state not in ('esperando', 'sin_llegada', 'ausente') then
      raise exception 'Este turno ya tiene llegada o no admite marcarla (estado: %).', v_state using errcode = '22023';
    end if;
    if p_event = 'late_seen' and v_state <> 'tarde' then
      raise exception 'Ese aviso ya no está activo.' using errcode = '22023';
    end if;
    if p_event = 'covered' and private.shift_cover_refusal(p_shift) is not null then
      raise exception '%', private.shift_cover_refusal(p_shift) using errcode = '22023';
    end if;
    if p_event = 'clock_review' and v_state <> 'reloj_revisar' then
      raise exception 'Esa hora ya fue revisada.' using errcode = '22023';
    end if;
  end if;

  if v_name is null and p_actor is not null then
    select full_name, role::text into v_name, v_role from public.profiles where id = p_actor;
  end if;

  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at,
                                   actor_id, actor_name, actor_role, reason, outcome, source_id,
                                   phone_at, clock_suspect, ref_id, decision,
                                   covered_by, covered_by_name, cover_from, cover_kind)
  values (v_company, v_site, p_shift, v_guard, p_event, p_via, v_at,
          p_actor, v_name, v_role, p_reason, p_outcome, p_source,
          p_at, p_event = 'clock_flag', p_ref, p_decision,
          p_covered_by, p_covered_name, p_cover_from, p_cover_kind)
  on conflict (event, source_id) where source_id is not null do nothing
  returning id into v_id;

  return v_id;
end $function$;

revoke all on function private.cover_auto_arrive(uuid, timestamptz, double precision, double precision, real, boolean, boolean, boolean),
  private.beat_settle(uuid, boolean, boolean) from public, anon, authenticated;

-- ───────────────────────── 6. Lo que entró último, arriba ─────────────────────────
CREATE OR REPLACE FUNCTION public.site_novelties(p_site uuid, p_limit integer DEFAULT 50)
 RETURNS TABLE(id uuid, body text, happened_at timestamp with time zone, created_at timestamp with time zone, author_name text, client_visible boolean, converted_at timestamp with time zone, case_no bigint, is_new boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_seen timestamptz;
begin
  if not private.novelty_can_see(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select sn.seen_at into v_seen from public.site_log_seen sn
   where sn.user_id = (select auth.uid()) and sn.site_id = p_site;
  return query
  select l.id, l.body, l.happened_at, l.created_at, coalesce(l.author_name, p.full_name),
         l.client_visible, l.converted_at, a.case_no::bigint,
         (v_seen is null or l.created_at > v_seen) and l.author_id is distinct from (select auth.uid())
    from public.site_log l
    left join public.profiles p on p.id = l.author_id
    left join public.alerts a on a.source = 'other' and a.source_id = l.id
   where l.site_id = p_site and l.category = 'novedad'
   order by l.created_at desc
   limit greatest(1, least(coalesce(p_limit, 50), 200));
end $function$;

-- Una hora de hace más de medio año lleva también el año: sin él, la de un teléfono con la fecha un año atrás se lee como de hoy.
create or replace function private.hora(p_company uuid, p_at timestamptz)
returns text language sql stable security definer set search_path = '' as $$
  with l as (
    select (p_at at time zone private.photo_tz()) t, (now() at time zone private.photo_tz())::date hoy
  )
  select case when l.t::date = l.hoy then '' when abs(l.t::date - l.hoy) < 180 then to_char(l.t, 'DD/MM ') else to_char(l.t, 'DD/MM/YYYY ') end
         || to_char(l.t, private.hora_formato(p_company))
    from l
$$;

-- ───────────────────────── 7. Lo que ocupa tablas de todos, al final ─────────────────────────
-- Un pánico nuevo escribe en la bitácora (private.panic_log): si esto se forma sin límite detrás de otra acción, el pánico se forma detrás. Se
-- espera 2 segundos por la bitácora y las otras dos se toman solo si están libres; si no, se suelta todo, se deja pasar a los demás y se intenta otra vez.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  for i in 1..10 loop
    begin
      perform set_config('lock_timeout', '2s', true);
      lock table public.site_log in share mode;
      lock table public.companies, public.sites in share row exclusive mode nowait;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then
      raise notice 'La bitácora, las empresas o los sitios estaban ocupados: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'La bitácora, las empresas o los sitios siguieron ocupados: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

alter table private.note_receipts add foreign key (company_id) references public.companies(id) on delete cascade,
  add foreign key (site_id) references public.sites(id) on delete cascade;
create index site_log_entered_idx on public.site_log (site_id, created_at desc);
