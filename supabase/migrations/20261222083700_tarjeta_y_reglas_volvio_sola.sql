-- Tarjeta de alertas y reglas de "volvió sola" (2026-12-22, prueba de Isaac en el Redmi: casos #331 y #325).
--
-- Causas:
--   1. "Apagado a mano" + "se apagó" daba "coincide" y la alerta se cerraba sola. Nadie decidía si apagar el teléfono en
--      turno es falta. Ahora todo corte a mano (apagado, modo avión, datos y Wi-Fi apagados: `private.cut_by_hand`) tiene
--      resultado propio, "a mano", y siempre lo decide el administrador.
--   2. La lista de alertas no traía lo que se sabe del regreso (quién dijo qué): solo se veía abriendo la tarjeta.
--      `alert_return_card` lo entrega como una columna más de la lista, con los mismos datos de `alert_return_info`.
--   3. "Fuera del puesto" y "Sin señales" dejaban configurar 1 minuto, pero el teléfono reporta cada 3: con menos de 2
--      latidos la alerta salta por un solo latido tarde. El mínimo pasa a 2 latidos. "Sin ubicación" no cambia (30 s).
--   4. "A quién se avisó" agrupaba por el número de la alarma, y el aviso al administrador repite el número del primero:
--      los dos salían con la hora del primero (#325: 8:11 en vez de 8:13). La tanda se numera por la hora en que salió.
--   5. Los informes de pánico pendientes se entregaban de a uno. `private.guard_pending_reports` los entrega todos y es
--      la única que dice cuáles faltan (contexto del guarda y contador).
--   6. El teléfono avisa el ahorro de batería (`perms.power_save`) y se ve en el tablero del sitio.
-- No borra ni reescribe historial. No toca el pánico, la escalera de lo demás ni Condominios.

-- ---------- 1. Cortado a mano (apagado, modo avión, datos y Wi-Fi apagados): siempre lo decide el administrador ----------
alter table public.alert_returns drop constraint if exists alert_returns_verdict_check;
alter table public.alert_returns add constraint alert_returns_verdict_check
  check (verdict in ('coincide', 'revisar', 'sin_comprobar', 'repetido', 'sin_pregunta', 'a_mano'));
alter table public.alert_returns drop constraint if exists alert_returns_phone_reason_check;
alter table public.alert_returns add constraint alert_returns_phone_reason_check
  check (phone_reason in ('apagado_a_mano', 'sin_bateria', 'apagado_brusco', 'sin_internet', 'modo_avion', 'app_cerrada', 'datos_apagados', 'sin_datos'));

-- Lo que solo pasa si alguien lo hace en el teléfono. Es la única lista: de aquí salen "decida si es falta" y que no se cierre sola.
create or replace function private.cut_by_hand(p_phone text) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(p_phone in ('apagado_a_mano', 'modo_avion', 'datos_apagados'), false)
$$;

CREATE OR REPLACE FUNCTION private.return_label(p_reason text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case p_reason
    when 'apagado' then 'se apagó el teléfono'
    when 'sin_bateria' then 'se quedó sin batería'
    when 'sin_cobertura' then 'no había señal o internet'
    when 'otro' then 'otro motivo'
    when 'apagado_a_mano' then 'apagado o reiniciado a mano'
    when 'apagado_brusco' then 'apagado de golpe, sin aviso (batería agotada, trabado o forzado)'
    when 'sin_internet' then 'encendido pero sin internet'
    when 'modo_avion' then 'modo avión activado a mano'
    when 'datos_apagados' then 'datos móviles y Wi-Fi apagados a mano'
    when 'sin_datos' then 'encendido sin internet, con los datos móviles apagados'
    when 'app_cerrada' then 'la app se cerró con el teléfono encendido (no se sabe quién la cerró)'
  end
$function$;

CREATE OR REPLACE FUNCTION private.power_clean(p jsonb, p_at timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  v_reason text;
  v_from timestamptz;
  v_to timestamptz;
  o jsonb := jsonb_build_object('v', 1);
begin
  if p is null or jsonb_typeof(p) <> 'object' then return null; end if;
  v_reason := p ->> 'reason';
  if v_reason is null or v_reason not in ('apagado_a_mano', 'sin_bateria', 'apagado_brusco', 'sin_internet', 'modo_avion', 'app_cerrada', 'datos_apagados', 'sin_datos') then
    return o;
  end if;
  begin
    v_from := (p ->> 'from')::timestamptz;
  exception when others then
    v_from := null;
  end;
  -- Solo vale un corte anterior a este latido y de las últimas 24 h.
  if v_from is null or v_from >= p_at or v_from < p_at - interval '24 hours' then return o; end if;
  o := o || jsonb_build_object('reason', v_reason, 'from', v_from);
  begin
    v_to := (p ->> 'to')::timestamptz;
  exception when others then
    v_to := null;
  end;
  if v_to >= v_from and v_to <= p_at then o := o || jsonb_build_object('to', v_to); end if;
  if (p ->> 'battery') ~ '^[0-9]{1,3}$' and (p ->> 'battery')::int <= 100 then
    o := o || jsonb_build_object('battery', (p ->> 'battery')::int);
  end if;
  if (p ->> 'fails') ~ '^[0-9]{1,5}$' then
    o := o || jsonb_build_object('fails', (p ->> 'fails')::int);
  end if;
  return o;
end $function$;


-- ¿El teléfono registró, en cualquier regreso de esta alerta, un corte a mano? (aunque después haya vuelto a cortarse)
create or replace function private.alert_cut_by_hand(p_alert uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.alert_returns r where r.alert_id = p_alert and private.cut_by_hand(r.phone_reason))
$$;

-- ¿La tiene que cerrar una persona? Además de lo que ya había: el teléfono se cortó a mano.
create or replace function private.alert_needs_person(p_alert uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.alerts a
                  where a.id = p_alert and a.case_state = 'escalated')
      or exists (select 1 from public.alert_returns r
                  where r.alert_id = p_alert and r.verdict in ('revisar', 'sin_comprobar', 'repetido', 'a_mano'))
      or private.alert_cut_by_hand(p_alert)
$$;

CREATE OR REPLACE FUNCTION private.return_check(p_guard text, p_phone text, p_battery integer, p_from timestamp with time zone, p_to timestamp with time zone, p_phone_from timestamp with time zone, p_phone_to timestamp with time zone)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case
    when p_guard is null then null
    when p_guard = 'otro' then case when private.cut_by_hand(p_phone) then 'a_mano' else 'revisar' end
    when p_phone is null then 'sin_comprobar'
    when p_guard = 'apagado' and p_phone not in ('apagado_a_mano', 'apagado_brusco', 'sin_bateria') then 'revisar'
    when p_guard = 'sin_bateria' and p_phone <> 'sin_bateria'
         and not (p_phone = 'apagado_brusco' and coalesce(p_battery, 100) <= 15) then 'revisar'
    when p_guard = 'sin_cobertura' and p_phone not in ('sin_internet', 'sin_datos', 'app_cerrada') then 'revisar'
    -- Datos móviles apagados y el Wi-Fi sin red: puede ser quien trabaja con el Wi-Fi del sitio o quien los apagó. No se
    -- le acusa, pero tampoco se cierra sola.
    when p_phone in ('app_cerrada', 'apagado_brusco', 'sin_datos') then 'sin_comprobar'
    -- Que haya estado apagado (o sin internet) un minuto no explica un corte de una hora.
    when p_phone_from is null or p_phone_from > p_from + private.return_slack() then 'revisar'
    when p_phone_to is null and p_phone <> 'sin_internet' then 'revisar'
    when p_phone_to < p_to - private.return_slack() then 'revisar'
    -- El guarda no tiene por qué apagar el teléfono en turno: que lo admita no lo cierra. Decide el administrador.
    when private.cut_by_hand(p_phone) then 'a_mano'
    else 'coincide'
  end
$function$;

CREATE OR REPLACE FUNCTION private.alert_return_settle(p_alert uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  r public.alert_returns%rowtype;
  b record;
  v_span text;
  v_phone text;
  v_said text;
  v_n int;
  v_orange int;
  v_case uuid;
  v_case_no text;
  v_check text;
  v_rep text;
begin
  select * into a from public.alerts where id = p_alert for update;
  if a.id is null or a.reviewed_at is not null or a.resolved_at is not null or a.case_state = 'closed' then
    return null;
  end if;
  -- Sin regreso anotado (la dueña, private.alert_cause_end, no dijo que la causa terminó) no hay nada que decidir.
  select * into r from public.alert_returns where alert_id = p_alert and superseded_at is null for update;
  if r.id is null or r.settled_at is not null then return r.verdict; end if;
  v_span := private.return_span(a.company_id, r.kind, r.from_at, r.to_at);

  -- Las que no llevan pregunta: se cierran solas al terminar la causa, como siempre.
  if r.kind <> 'sin_senales' then
    perform private.alert_return_close(a.id, r.id, 'sin_pregunta', 'Resuelta sola: ' || v_span || '.');
    return 'sin_pregunta';
  end if;

  -- El dato del teléfono: el primer latido desde que volvió que traiga el motivo del corte.
  if r.phone_at is null then
    select x.* into b from public.guard_beats x
     where x.guard_id = r.guard_id and x.power is not null
       and x.received_at >= r.to_at - interval '10 seconds' and x.received_at < r.to_at + interval '30 minutes'
     order by (x.power ? 'reason') desc, x.received_at
     limit 1;
    if found then
      update public.alert_returns
         set can_ask = true,
             phone_reason = b.power ->> 'reason',
             phone_from = (b.power ->> 'from')::timestamptz,
             phone_to = (b.power ->> 'to')::timestamptz,
             phone_battery = coalesce((b.power ->> 'battery')::int, b.battery_pct),
             phone_fails = (b.power ->> 'fails')::int,
             phone_model = b.phone_model, phone_android = b.android, phone_build = b.app_build,
             phone_at = case when b.power ? 'reason' then b.received_at end
       where id = r.id
      returning * into r;
    elsif not r.can_ask and exists (select 1 from public.guard_beats x
                                     where x.guard_id = r.guard_id and x.power is not null and x.received_at > now() - interval '30 days') then
      -- Su app sí sabe mandar el dato y esta vez no llegó: no se trata como app anterior. Se le pregunta igual.
      update public.alert_returns set can_ask = true where id = r.id returning * into r;
    end if;
  end if;
  v_phone := case when r.phone_reason is not null
                  then ' El teléfono registró: ' || private.return_label(r.phone_reason)
                       || coalesce(', de ' || private.hora(a.company_id, r.phone_from) || ' a '
                                   || private.hora(a.company_id, coalesce(r.phone_to, r.to_at)), '')
                       || coalesce(', batería ' || r.phone_battery || ' %', '') || '.'
                  else ' Sin dato del teléfono.' end;

  -- App anterior (no manda su dato): no se le puede preguntar. Se cierra sola cuando reporta con regularidad.
  if not r.can_ask then
    select orange_s into v_orange from private.presence_rule('silent', a.site_id);
    if private.beats_steady(r.guard_id, v_orange) then
      perform private.alert_return_close(a.id, r.id, 'sin_pregunta',
        'Resuelta sola: ' || v_span || '. El teléfono volvió a reportar con regularidad.');
      return 'sin_pregunta';
    end if;
    return null;
  end if;

  -- Se le pregunta al guarda (una vez).
  if r.asked_at is null then
    update public.alert_returns
       set asked_at = now(), ask_until = now() + make_interval(mins => private.return_answer_minutes())
     where id = r.id;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'note',
            'El teléfono volvió a reportar: ' || v_span || '.' || v_phone || ' Se le preguntó al guarda qué pasó; tiene '
            || private.return_answer_minutes() || ' minutos para responder.');
    begin
      perform private.push_enqueue(r.guard_id, a.company_id, 'que_paso', '¿Qué pasó con el teléfono?',
        'Estuvo ' || v_span || '. Abra la app y responda.',
        'que_paso:' || r.id::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id),
        make_interval(mins => private.return_answer_minutes()));
    exception when others then
      perform private.server_error('alert_return_settle', sqlerrm);
    end;
    return null;
  end if;

  -- No ha respondido.
  if r.guard_answered_at is null then
    if r.thawed_at is not null or now() < r.ask_until then return null; end if;
    -- Venció el plazo: que el teléfono vuelva no prueba que el guarda esté bien. La escalera sigue y suena a quien toca.
    update public.alert_returns set thawed_at = now() where id = r.id;
    perform private.alert_cause_thaw(a.id);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'note',
            'El guarda no responde: el teléfono volvió a las ' || private.hora(a.company_id, r.to_at)
            || ', pero no contestó qué pasó en ' || private.return_answer_minutes() || ' minutos. Llámelo.');
    begin
      perform private.alert_ring(a.id, '⚠ El guarda no responde: ' || left(a.title, 60),
        'El teléfono volvió, pero el guarda no contestó qué pasó en ' || private.return_answer_minutes() || ' min. Llámelo.');
    exception when others then
      perform private.server_error('alert_return_settle', sqlerrm);
    end;
    -- Lo cortaron a mano y nadie explica por qué: no espera la escalera ni lo puede cerrar el supervisor, va al administrador.
    if private.alert_cut_by_hand(a.id) then
      perform private.alert_auto_escalate(a.id,
        'A mano: durante el turno alguien apagó el teléfono o le cortó el internet, y el guarda no contestó qué pasó. Decida si es falta.',
        '⚠ Cortado a mano, el guarda no responde: ', 'Revísela y ciérrela con resultado.');
    end if;
    return null;
  end if;

  -- Respondió: se compara con el teléfono y se mira si se repite.
  v_said := ' El guarda dijo: ' || private.return_label(r.guard_reason)
            || coalesce(' ("' || nullif(trim(r.guard_note), '') || '")', '') || '.';
  v_check := private.return_check(r.guard_reason, r.phone_reason, r.phone_battery, r.from_at, r.to_at, r.phone_from, r.phone_to);
  -- El teléfono se cortó a mano en un regreso anterior de esta misma alerta: que este último coincida no lo borra.
  if v_check = 'coincide' and private.alert_cut_by_hand(a.id) then v_check := 'a_mano'; end if;
  -- Cuántos cortes van en los últimos días. Cuentan todos los que terminaron, también los de una alerta que siguió abierta
  -- y volvió a pasar (superseded con resultado); no el que volvió a cortarse antes de tener resultado: es el mismo.
  select count(*) into v_n from public.alert_returns x
   where x.guard_id = r.guard_id and x.kind = 'sin_senales' and (x.superseded_at is null or x.settled_at is not null)
     and x.to_at > now() - make_interval(days => private.return_repeat_days());
  update public.alert_returns set repeat_n = v_n where id = r.id;
  v_rep := v_n || ' veces sin señal en ' || private.return_repeat_days() || ' días con este guarda.';
  if v_check <> 'coincide' then
    perform private.alert_return_case(a.id, r.id, v_check,
      case when v_check = 'a_mano'
           then 'A mano: durante el turno alguien apagó el teléfono o le cortó el internet. Decida si es falta.'
           when v_check = 'revisar' and r.guard_reason = 'otro'
           then 'Revisar: el guarda dio otro motivo.'
           when v_check = 'revisar'
           then 'Revisar: lo que dijo el guarda no coincide con lo que registró el teléfono, o no explica todo el corte.'
           else 'Sin comprobar: el teléfono no confirma lo que dijo el guarda. Queda para revisar.' end
      || ' Estuvo ' || v_span || '.' || v_said || v_phone
      || case when v_n >= private.return_repeat_count() then ' Además se repite: ' || v_rep else '' end,
      case v_check when 'revisar' then '⚠ Revisar (no coincide): ' when 'a_mano' then '⚠ Cortado a mano: ' else '⚠ Revisar (sin comprobar): ' end);
    return v_check;
  end if;
  -- Se repite: siempre queda en un caso. Si el caso "se repite" de este guarda sigue abierto, se suma a él.
  if v_n >= private.return_repeat_count() then
    select x.alert_id, coalesce(' #' || c.case_no, '') into v_case, v_case_no
      from public.alert_returns x join public.alerts c on c.id = x.alert_id
     where x.guard_id = r.guard_id and x.verdict = 'repetido' and x.alert_id <> a.id
       and c.company_id = a.company_id and c.case_state <> 'closed' and c.reviewed_at is null
     order by x.settled_at desc limit 1;
    v_said := v_span || '.' || v_said || v_phone;
    if v_case is not null then
      perform private.alert_return_join(v_case, 'Se repitió otra vez: ' || v_rep || ' Esta vez estuvo ' || v_said);
      perform private.alert_return_close(a.id, r.id, 'repetido',
        'Se sumó al caso' || v_case_no || ' "se repite", que sigue abierto. Estuvo ' || v_said, v_case);
    else
      perform private.alert_return_case(a.id, r.id, 'repetido',
        'Se repite: ' || v_rep || ' Esta vez estuvo ' || v_said || ' Revise si es el teléfono, la cobertura del sitio o el guarda.',
        '⚠ Se repite (' || v_n || ' en ' || private.return_repeat_days() || ' días): ');
    end if;
    return 'repetido';
  end if;
  perform private.alert_return_close(a.id, r.id, 'coincide', 'Resuelta sola: ' || v_span || '.' || v_said || v_phone || ' Coincide.');
  return 'coincide';
end $function$;

CREATE OR REPLACE FUNCTION private.alert_return_data(p_alert uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'kind', r.kind, 'from', r.from_at, 'to', r.to_at,
    'minutes', greatest(0, round(extract(epoch from (r.to_at - r.from_at)) / 60))::int,
    'span', private.return_span(r.company_id, r.kind, r.from_at, r.to_at),
    'hold', private.alert_cause_over(a),
    'state', case
      when r.verdict is not null then r.verdict
      when r.thawed_at is not null and r.guard_answered_at is null then 'sin_respuesta'
      when r.asked_at is not null and r.guard_answered_at is null then 'preguntando'
      else 'esperando' end,
    'ask_until', r.ask_until,
    'guard', case when r.guard_answered_at is not null then jsonb_build_object(
      'reason', r.guard_reason, 'label', private.return_label(r.guard_reason), 'note', r.guard_note, 'at', r.guard_answered_at) end,
    'phone', case when r.can_ask or r.phone_reason is not null then jsonb_build_object(
      'reason', r.phone_reason, 'label', private.return_label(r.phone_reason), 'from', r.phone_from, 'to', coalesce(r.phone_to, r.to_at),
      'battery', r.phone_battery, 'fails', r.phone_fails, 'model', r.phone_model, 'android', r.phone_android,
      'build', r.phone_build) end,
    'mismatch', coalesce(private.return_check(r.guard_reason, r.phone_reason, r.phone_battery, r.from_at, r.to_at, r.phone_from, r.phone_to) = 'revisar', false),
    -- Los dos dicen lo mismo, pero ese motivo no cubre todo el corte (sería "coincide" o "a mano" si lo cubriera).
    'partial', coalesce(private.return_check(r.guard_reason, r.phone_reason, r.phone_battery, r.from_at, r.to_at, r.phone_from, r.phone_to) = 'revisar'
                    and private.return_check(r.guard_reason, r.phone_reason, r.phone_battery, r.from_at, r.to_at, r.from_at, r.to_at) <> 'revisar', false),
    'by_hand', private.alert_cut_by_hand(r.alert_id),
    'repeat_n', r.repeat_n, 'repeat_days', private.return_repeat_days(),
    'note', r.verdict_note)
  from public.alert_returns r
  join public.alerts a on a.id = r.alert_id
  where r.alert_id = p_alert and r.superseded_at is null
$function$;

-- ---------- 2. El veredicto en la lista ----------
-- Columna calculada de `alerts` (select=...,alert_return_card). Pasa por alert_return_info: quien no ve la alerta no ve nada.
create or replace function public.alert_return_card(a public.alerts) returns jsonb
language sql stable set search_path = '' as $$
  select case when a.source = 'presence' then public.alert_return_info(a.id) end
$$;
revoke all on function public.alert_return_card(public.alerts) from public, anon;
grant execute on function public.alert_return_card(public.alerts) to authenticated;

-- ---------- 3. Mínimo de 2 latidos ----------
-- Cada cuánto reporta el teléfono (DutyService.EVERY_MS). Cambiarlo ahí obliga a cambiarlo aquí.
create or replace function private.beat_seconds() returns int
language sql immutable set search_path = '' as $$ select 180 $$;

create or replace function private.presence_limits(p_kind text)
returns table(title text, def_orange int, def_red int, min_orange int, max_orange int, min_red int, max_red int)
language sql immutable set search_path = '' as $$
  select v.t, v.d_o, v.d_r, v.mn_o, v.mx_o, v.mn_r, v.mx_r from (values
    -- "Sin ubicación" lo dice el propio teléfono en un latido: no depende de que falte uno.
    ('gps',     'Guarda sin ubicación',      30,  600,   30, 3600,  600, 7200),
    ('outside', 'Guarda fuera del puesto',  600, 1200, 2 * private.beat_seconds(), 3600, 2 * private.beat_seconds() + 300, 7200),
    ('silent',  'Sin señales del guarda',   360, 1800, 2 * private.beat_seconds(), 3600, 2 * private.beat_seconds() + 300, 7200)
  ) v(k, t, d_o, d_r, mn_o, mx_o, mn_r, mx_r) where v.k = p_kind
$$;

-- Los sitios que tuvieran menos suben al mínimo nuevo (en la base real no hay ninguno; en pruebas puede haber).
update public.site_presence_timing t
   set orange_s = greatest(t.orange_s, l.min_orange),
       red_s = greatest(t.red_s, l.min_red, greatest(t.orange_s, l.min_orange) + 300),
       updated_at = now()
  from private.presence_limits('silent') l
 where t.kind in ('silent', 'outside') and (t.orange_s < l.min_orange or t.red_s < l.min_red);

-- ---------- 4. A quién se avisó: una tanda por cada vez que salió ----------
CREATE OR REPLACE FUNCTION private.alert_rings_data(p_alert uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object(
           'at', o.created_at, 'ring', o.tanda,
           'name', p.full_name, 'role', p.role,
           'phone', o.sent_at is not null,
           'web', o.web_heard_at is not null,
           'state', case when o.sent_at is not null or o.web_heard_at is not null then 'ok'
                         when o.last_error like 'ya no hizo falta%' then 'moot'
                         when o.last_error = 'sin teléfono registrado' then 'nowhere'
                         when o.tries >= 3 or o.expires_at < now() then 'failed'
                         else 'pending' end)
           order by o.created_at, p.full_name), '[]'::jsonb)
    from public.alerts a
    cross join lateral (
      select x.*, dense_rank() over (order by x.created_at, coalesce((x.data ->> 'ring')::int, 0))::int as tanda
        from public.push_outbox x
       where x.subject_id in (a.id, case when a.source = 'panic' then a.source_id end)
         and (x.kind = 'panic' or (x.kind = 'alert' and x.data ? 'ring'))) o
    join public.profiles p on p.id = o.user_id
   where a.id = p_alert
     and (a.company_id = private.user_company() or private.user_role()::text = 'super_admin')
$function$;

-- ---------- 5. Todos los informes de pánico pendientes ----------
create or replace function private.guard_pending_reports(p_uid uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('panic_id', pe.id, 'site_id', pe.site_id, 'at', pe.happened_at)
                            order by pe.created_at desc), '[]'::jsonb)
    from public.panic_events pe
   where pe.sender_id = p_uid and pe.site_id is not null and pe.created_at > now() - interval '24 hours'
     and not exists (select 1 from public.incident_reports ir where ir.panic_event_id = pe.id)
$$;
revoke all on function private.guard_pending_reports(uuid) from public, anon, authenticated;

create or replace function public.guard_pending_report_count() returns integer
language sql stable security definer set search_path = '' as $$
  select jsonb_array_length(private.guard_pending_reports((select auth.uid())))
$$;

CREATE OR REPLACE FUNCTION public.guard_context()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_me public.profiles%rowtype;
begin
  select * into v_me from public.profiles where id = v_uid and active and role = 'guard';
  if not found then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'server_time', now(), 'duty', private.guard_duty_now(v_uid), 'duty_lost', private.guard_duty_lost(v_uid), 'covering', private.guard_covering(v_uid),
    'guard', jsonb_build_object('id', v_me.id, 'name', v_me.full_name, 'phone', v_me.phone,
                                'avatar_path', v_me.avatar_path),
    'company', (select jsonb_build_object('id', c.id, 'name', c.name, 'code', c.code,
                                          'face_required', c.face_required)
                from public.companies c where c.id = v_me.company_id),
    'sites', coalesce((
      select jsonb_agg(jsonb_build_object(
        'site_id', s.id, 'name', s.name, 'address', s.address,
        'lat', s.lat, 'lng', s.lng, 'radius_m', s.radius_m,
        'visitor_control', s.visitor_control, 'rounds_required', s.rounds_required,
        'vehicle_doc_rule', s.vehicle_doc_rule, 'entry_mode', s.entry_mode,
        'site_mode', s.site_mode,
        'units', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'label', u.label) order by u.sort_order), '[]'::jsonb)
                  from public.site_units u where u.site_id = s.id and u.active),
        'emergency', (select coalesce(jsonb_agg(jsonb_build_object('kind', en.kind, 'label', en.label, 'phone', en.phone)
                       order by en.sort_order), '[]'::jsonb)
                      from public.site_emergency_numbers en where en.site_id = s.id and en.active),
        'sms_contacts', (select coalesce(jsonb_agg(jsonb_build_object('name', c.full_name, 'phone', c.phone, 'wave', c.wave)
                          order by c.wave, c.full_name), '[]'::jsonb)
                         from (select sp.full_name, sp.phone, 1 as wave
                                 from public.supervisor_sites ss2
                                 join public.profiles sp on sp.id = ss2.supervisor_id and sp.active and sp.role = 'supervisor'
                                where ss2.site_id = s.id and sp.phone is not null
                               union all select mo.full_name, mo.phone, 1
                                 from public.profiles mo
                                where mo.company_id = s.company_id and mo.active and mo.role = 'monitoreo'
                                  and mo.phone is not null
                                  and (mo.id in (select private.monitor_on_duty(s.company_id))
                                       or not exists (select 1 from private.monitor_on_duty(s.company_id)))
                               union all
                               select ad.full_name, ad.phone, 2
                                 from public.profiles ad
                                where ad.company_id = s.company_id and ad.active and ad.role = 'company_admin'
                                  and ad.phone is not null) c),
        'my_post_id', gs.post_id,
        'posts', (select coalesce(jsonb_agg(jsonb_build_object(
                     'id', p.id, 'name', p.name, 'orders', p.orders, 'orders_updated_at', p.orders_updated_at,
                     'cover_from', p.cover_from, 'cover_to', p.cover_to, 'shift_hours', p.shift_hours,
                     'last', (select jsonb_build_object('kind', h.kind, 'actor_id', h.actor_id,
                                                        'actor_name', a.full_name, 'at', h.created_at)
                              from public.post_handovers h
                              left join public.profiles a on a.id = h.actor_id
                              where h.post_id = p.id
                              order by h.created_at desc, h.id desc limit 1))
                   order by p.sort_order), '[]'::jsonb)
                  from public.site_posts p where p.site_id = s.id and p.active),
        'supervisors', (select coalesce(jsonb_agg(jsonb_build_object(
                           'id', sp.id, 'name', sp.full_name, 'phone', sp.phone, 'avatar_path', sp.avatar_path)
                         order by (sp.phone is null), sp.full_name), '[]'::jsonb)
                        from public.supervisor_sites ss
                        join public.profiles sp on sp.id = ss.supervisor_id and sp.active and sp.role = 'supervisor'
                        where ss.site_id = s.id))
        order by s.name)
      from public.guard_sites gs
      join public.sites s on s.id = gs.site_id and s.active
      where gs.guard_id = v_uid and gs.active), '[]'::jsonb),
    'shifts', coalesce((
      select jsonb_agg(jsonb_build_object('id', sh.id, 'site_id', sh.site_id, 'post_id', sh.post_id,
                                          'starts_at', sh.starts_at, 'ends_at', sh.ends_at)
                       order by sh.starts_at)
      from public.shifts sh
      where sh.guard_id = v_uid and not sh.cancelled
        and sh.ends_at > now() - interval '12 hours' and sh.starts_at < now() + interval '36 hours'), '[]'::jsonb),
    'docs', coalesce((
      select jsonb_agg(jsonb_build_object('name', d.type_name, 'expires_on', d.expires_on,
                                          'status', d.status, 'days_left', d.days_left))
      from public.document_alerts(v_me.company_id, 30) d
      where d.owner_id = v_uid), '[]'::jsonb),
    'responses', coalesce((
      select jsonb_agg(jsonb_build_object('alert_id', al.id, 'title', al.title, 'kind', al.response_kind,
                                          'name', al.response_name, 'note', al.response_note, 'at', al.response_at)
                       order by al.response_at desc)
      from public.alerts al
      where al.guard_id = v_uid and al.response_at > now() - interval '12 hours'), '[]'::jsonb),
    -- Todos los pánicos que siguen sin informe, del más nuevo al más viejo. 'pending_report' (uno solo) es para los APK anteriores.
    'pending_reports', private.guard_pending_reports(v_uid),
    'pending_report', private.guard_pending_reports(v_uid) -> 0
  );
end $function$;

-- ---------- 6. "Ahorro de batería" encendido ----------
-- El teléfono lo avisa al momento (perms.power_save). Se muestra junto a lo que le falta al teléfono; no impide aprobarlo.

create or replace function private.guard_phone_warnings(p jsonb) returns text[]
language sql immutable set search_path = '' as $$
  select private.guard_perms_missing(p)
         || case when coalesce((p ->> 'power_save')::boolean, false) then array['ahorro de batería encendido'] else '{}'::text[] end
$$;

CREATE OR REPLACE FUNCTION public.site_guard_presence(p_site uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_company uuid;
begin
  select company_id into v_company from public.sites where id = p_site;
  if v_company is null or not coalesce(
       (select private.user_role()) = 'super_admin'
       or v_company = (select private.my_admin_company())
       or p_site = any (((select private.my_supervised_sites()))::uuid[])
       or v_company = (select private.monitor_company()), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'guard_id', gp.guard_id,
             'seen_at', gp.last_beat_at,
             'battery', gp.battery_pct,
             'charging', gp.charging,
             'inside_site', gp.inside_site,
             'distance_m', round(gp.distance_m),
             'missing', to_jsonb(private.guard_phone_warnings(gp.perms))))
      from public.guard_presence gp
     where gp.site_id = p_site and gp.last_beat_at > now() - interval '24 hours'), '[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION public.guard_app_info(p_guard uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
             'missing', to_jsonb(private.guard_phone_warnings(gp.perms)),
             'phone_label', (select f.label from public.company_phones f
                              where f.company_id = v_co and f.phone_key = gp.phone_key))
      from public.guard_presence gp where gp.guard_id = p_guard);
end $function$;

-- ---------- Monitoreo atiende a distancia: nunca "en camino" ni con hora de llegada (pánico #332 de Seguridad Guatemala) ----------
-- Causa: attend_panic anotaba en la alerta lo mismo para todos (attend_state = 'en_camino' y attend_eta a 10 min), y de ahí
-- leen las tarjetas de todos los roles. Ahora hay un estado propio, 'a_distancia', sin hora. El reloj del pánico no cambia:
-- vive en panic_events.help_eta y, si nadie marca "Llegué al sitio", vuelve a sonar, lo atienda quien lo atienda.
alter table public.alerts drop constraint if exists alerts_attend_state_check;
alter table public.alerts add constraint alerts_attend_state_check
  check (attend_state in ('en_camino', 'tomada', 'a_distancia', 'en_sitio', 'tarde'));

CREATE OR REPLACE FUNCTION private.alert_status(a alerts)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case
    when a.case_state = 'closed' then 'cerrada'
    when a.review_pending and a.resolved_at is not null and a.reviewed_at is null and a.case_state = 'open' then 'por_decidir'
    when a.reviewed_at is not null or a.resolved_at is not null then 'resuelta'
    when private.alert_cause_over(a) then 'volvio_sola'
    when a.cover_state = 'cubierto' or a.attend_state = 'en_sitio' then 'en_sitio'
    when a.cover_state = 'tarde' or a.attend_state = 'tarde' then 'tomada_vencida'
    when a.cover_state = 'en_camino' or a.attend_state in ('en_camino', 'a_distancia')
         or (a.attend_state = 'tomada' and a.response_kind = 'on_way') then 'tomada'
    when private.alert_level(a) = 'yellow' then 'cuando_se_pueda'
    else 'nueva'
  end
$function$;

CREATE OR REPLACE FUNCTION private.alert_state(a alerts)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case
    when a.case_state = 'closed' then 'caso_cerrado'
    when a.resolved_at is not null or a.reviewed_at is not null then 'resuelta'
    when a.cover_state = 'cubierto' or a.attend_state = 'en_sitio' then 'en_sitio'
    when a.cover_state = 'en_camino' or a.attend_state in ('en_camino', 'tomada', 'a_distancia') then 'en_camino'
    else 'abierta'
  end
$function$;

CREATE OR REPLACE FUNCTION public.attend_panic(p_id uuid, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  e public.panic_events%rowtype;
  v_name text;
  v_eta timestamptz;
  v_hm text;
  v_goes boolean;
begin
  select * into e from public.panic_events where id = p_id for update;
  if not found or not coalesce(
       (v_role = 'company_admin' and private.user_company() = e.company_id)
       or (v_role = 'supervisor' and exists (select 1 from public.supervisor_sites ss
                                             where ss.site_id = e.site_id and ss.supervisor_id = v_uid))
       or private.monitor_company() = e.company_id, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- Ya cerrado: no se atiende, no se avisa a nadie (ni al guarda) y no se toca el caso.
  if e.closed_at is not null then
    return false;
  end if;
  if e.attended_at is not null then
    return e.attended_by = v_uid;
  end if;
  if p_eta is not null and (p_eta < now() - interval '1 minute' or p_eta > now() + interval '30 minutes') then
    raise exception 'La hora estimada de llegada debe ser dentro de los próximos 30 minutos.' using errcode = '22023';
  end if;
  v_eta := coalesce(p_eta, now() + interval '10 minutes');
  -- Va al sitio quien toca "VOY EN CAMINO" (supervisor y administración); monitoreo toca "ATENDIENDO". Es el mismo
  -- criterio de la pantalla (PanicHelpStatus.onTheWay).
  v_goes := v_role in ('supervisor', 'company_admin');
  v_hm := private.hora(e.company_id, v_eta);
  select full_name into v_name from public.profiles where id = v_uid;
  update public.panic_events
     set attended_by = v_uid, attended_name = v_name, attended_at = now(), help_eta = v_eta,
         help_arrived_at = null, help_arrived_by = null, help_arrived_name = null
   where id = p_id;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (e.company_id, v_uid, 'panic_attended', e.sender_id, p_id::text);
  -- La alerta del pánico pasa a "en camino" (o "a distancia", sin hora de llegada, si la atiende monitoreo) y SIGUE
  -- ROJA (abierta hasta que alguien la cierre).
  update public.alerts a
     set severity = 'red', attend_state = case when v_goes then 'en_camino' else 'a_distancia' end, attend_by = v_uid, attend_name = v_name,
         attend_eta = case when v_goes then v_eta end, attend_since = now(), attend_arrived_at = null
   where a.source = 'panic' and a.source_id = p_id and a.resolved_at is null and a.case_state <> 'closed';
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, v_uid, v_name, 'system', 'timeline',
         case when v_goes then 'Ayuda en camino: ' || coalesce(v_name, 'alguien') || ' llega a las ' || v_hm || '. Si nadie marca "Llegué al sitio" a esa hora'
              else 'Monitoreo lo atiende a distancia: ' || coalesce(v_name, 'alguien') || '. Si nadie marca "Llegué al sitio" antes de las ' || v_hm end
         || ', el pánico vuelve a sonar.'
    from public.alerts a where a.source = 'panic' and a.source_id = p_id;
  begin
    perform private.push_enqueue(e.sender_id, e.company_id, 'alert_response',
      case when v_goes then '🚨 Ayuda en camino' else '🚨 Ya lo atienden' end,
      coalesce(v_name, 'Alguien')
        || case when v_goes then ' va hacia usted · llega a las ' || v_hm || '. Mantenga la calma y su ubicación.'
                else ' atiende su pánico a distancia, desde monitoreo. Póngase a salvo y llame si puede.' end,
      'panic_help:' || p_id::text || ':' || extract(epoch from now())::bigint::text,
      jsonb_build_object('site_id', e.site_id), interval '2 hours');
  exception when others then
    raise warning 'attend_panic push: %', sqlerrm;
  end;
  return true;
end $function$;

CREATE OR REPLACE FUNCTION private.panic_help_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  e record;
  n int := 0;
  v_hm text;
begin
  for e in
    select pe.id, pe.company_id, pe.site_id, pe.post_id, pe.attended_name, pe.attended_role::text as attended_role, pe.help_eta
      from public.panic_events pe
     where pe.closed_at is null and pe.attended_at is not null and pe.help_arrived_at is null and pe.help_eta <= now()
       and pe.created_at > now() - interval '12 hours'
     for update skip locked
  loop
    v_hm := private.hora(e.company_id, e.help_eta);
    update public.panic_events
       set attended_by = null, attended_name = null, attended_at = null, help_eta = null,
           escalated_at = now(), reopen_count = reopen_count + 1
     where id = e.id;
    update public.alerts a
       set severity = 'red', attend_state = 'tarde', attend_orig_sev = null,
           case_state = 'escalated', escalated_at = coalesce(a.escalated_at, now()),
           escalated_name = coalesce(a.escalated_name, 'Sistema'), escalated_auto = coalesce(a.escalated_auto, true)
     where a.source = 'panic' and a.source_id = e.id and a.resolved_at is null and a.case_state <> 'closed';
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'escalated',
           'El pánico vuelve a sonar: ' || coalesce(e.attended_name, 'quien atendía')
           || case when e.attended_role = 'monitoreo' then ' lo atendía a distancia y a las ' || v_hm || ' nadie había marcado "Llegué al sitio".'
                   else ' dijo que llegaba a las ' || v_hm || ' y nadie marcó "Llegué al sitio".' end
      from public.alerts a where a.source = 'panic' and a.source_id = e.id;
    insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
    select a.company_id, a.id, a.site_id, a.guard_id, 'auto_escalated', 'Sistema', 'system',
           'El pánico volvió a sonar: nadie marcó llegada antes de las ' || v_hm || '.'
      from public.alerts a where a.source = 'panic' and a.source_id = e.id;
    if e.site_id is not null then
      insert into public.site_log (id, company_id, site_id, post_id, author_name, author_label, category, body, happened_at)
      values (gen_random_uuid(), e.company_id, e.site_id, e.post_id, 'Sistema', 'Sistema', 'panico',
              'El pánico vuelve a sonar: nadie marcó llegada antes de las ' || v_hm, now());
    end if;
    begin
      perform private.panic_ring(e.id, 'reopen');
    exception when others then
      perform private.server_error('panic_help_tick', sqlerrm);
    end;
    n := n + 1;
  end loop;
  return n;
end $function$;

-- Lo que esté abierto en este momento queda dicho igual que lo nuevo.
update public.alerts a
   set attend_state = 'a_distancia', attend_eta = null
  from public.panic_events e
 where a.source = 'panic' and a.source_id = e.id and a.attend_state = 'en_camino' and a.case_state <> 'closed'
   and e.closed_at is null and e.attended_role = 'monitoreo';

-- ---------- Qué solo cierra el administrador (revisión del PR 193, F1) ----------
-- Causa: case_close solo le reservaba lo que alguien pasó a mano; lo que sube el sistema (también un "cortado a mano") lo
-- podía cerrar el supervisor o monitoreo, y la pantalla repetía esa misma regla por su cuenta. Ahora hay UNA dueña, y la
-- usan case_close y la pantalla (alert_admin_only). Vale también mientras se espera la respuesta del guarda.
create or replace function private.case_admin_only(a public.alerts) returns boolean
language sql stable security definer set search_path = '' as $$
  select (a.case_state = 'escalated' and not coalesce(a.escalated_auto, false)) or private.alert_cut_by_hand(a.id)
$$;
revoke all on function private.case_admin_only(public.alerts) from public, anon, authenticated;

create or replace function private.case_admin_only_of(p_alert uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select private.case_admin_only(x) from public.alerts x where x.id = p_alert
$$;
-- Columna calculada de `alerts`. Con las reglas de quien pregunta: sobre una alerta que no ve, no dice nada.
create or replace function public.alert_admin_only(a public.alerts) returns boolean
language sql stable set search_path = '' as $$
  select private.case_admin_only_of(x.id) from public.alerts x where x.id = a.id
$$;
revoke all on function private.case_admin_only_of(uuid) from public, anon;
grant execute on function private.case_admin_only_of(uuid) to authenticated;
revoke all on function public.alert_admin_only(public.alerts) from public, anon;
grant execute on function public.alert_admin_only(public.alerts) to authenticated;

CREATE OR REPLACE FUNCTION public.case_close(p_alert_id uuid, p_outcome text, p_fault_type text DEFAULT NULL::text, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text := private.alert_actor_role();
  v_who text := private.alert_role_label(private.alert_actor_role());
  v_note text := left(private.norm_text(p_note), 300);
  v_ft text := p_fault_type;
  v_text text;
  v_site text;
begin
  if p_outcome is null or p_outcome not in ('justified', 'fault') then
    raise exception 'elige el resultado: justificada o falta del guarda' using errcode = '22023';
  end if;
  if p_outcome = 'fault' and (v_ft is null or v_ft not in
       ('late', 'unauthorized_break', 'photo_missing', 'round_missed', 'off_site', 'absent', 'other')) then
    raise exception 'elige el tipo de falta' using errcode = '22023';
  end if;
  if p_outcome = 'justified' then v_ft := null; end if;
  if v_note is null or length(v_note) < 3 then
    raise exception 'escribe una nota: por qué se cierra así' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_state = 'closed' then
    raise exception 'el caso ya está cerrado' using errcode = '22023';
  end if;
  if private.case_admin_only(a) and not private.is_admin_of(a.company_id) then
    raise exception 'este caso solo lo cierra el administrador' using errcode = '42501';
  end if;
  if p_outcome = 'fault' and a.guard_id is null then
    raise exception 'esta alerta no es de un guarda: no se le puede registrar una falta' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_text := case when p_outcome = 'fault' then 'Falta del guarda: ' || private.fault_label(v_ft) else 'Justificada' end;

  update public.alerts
     set case_state = 'closed', case_outcome = p_outcome, fault_type = v_ft, case_note = v_note,
         closed_at = now(), closed_by = v_uid, closed_name = v_name, closed_role = v_role,
         review_pending = false,
         resolved_at = now(), resolved_by = v_uid, resolved_name = v_name, resolved_note = v_note,
         reviewed_at = now(), reviewed_by = v_uid, review_note = v_note,
         review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end
   where id = a.id;
  if a.source = 'verification' then
    update public.shift_verifications
       set reviewed_by = v_uid, reviewed_at = now(),
           review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end
     where id = a.source_id;
  end if;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, outcome, fault_type, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'closed', v_uid, v_name, v_role, p_outcome, v_ft, v_note);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'resolved',
          left('Caso cerrado · ' || v_text || ' · ' || v_note, 600));
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category,
                                 body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
            left(a.title || ' · RESUELTA: ' || v_text || ' · ' || v_note, 2000), now());
  end if;
  -- Al guarda solo le llega el cierre que lo afecta: una FALTA en su historial (Isaac 2026-12-18). Un cierre
  -- justificado no le pide nada; la consecuencia, si la hay, le llega aparte ("Tienes una consecuencia por firmar").
  if a.guard_id is not null and a.guard_id <> v_uid and p_outcome = 'fault' then
    begin
      select s.name into v_site from public.sites s where s.id = a.site_id;
      perform private.push_enqueue(
        a.guard_id, a.company_id, 'alert_response',
        case when p_outcome = 'fault' then 'Se registró una falta en tu historial'
             else 'Se cerró el caso #' || coalesce(a.case_no::text, '') end,
        a.title || coalesce(' · ' || v_site, '') || ' · cerrado por ' || v_who || ' · ' || v_text || ' · ' || v_note,
        'case_closed:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    exception when others then
      raise warning 'case_close push: %', sqlerrm;
    end;
  end if;
end $function$;

-- ===== Cortado a mano, pero cerraron la alerta antes de que el teléfono volviera (2.ª revisión del PR 193, F3) =====
-- Mientras el teléfono está apagado nadie puede saber que fue a mano: el supervisor o monitoreo cierran de buena fe. El
-- dato llega después, con el primer latido, cuando ya no hay alerta abierta que lo reciba. Dueña única de ese caso: se
-- mira la última alerta "Sin señales" de ESE corte; si está cerrada, no la cerró un administrador y nunca tuvo dato del
-- teléfono, nace un caso ligado, ya en manos del administrador. La vieja no se reabre. Una vez por alerta.
CREATE OR REPLACE FUNCTION private.alert_notify()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_site text;
  u uuid;
begin
  if new.severity not in ('red', 'orange') or new.source = 'panic'
     or (new.source = 'relief' and new.title not in ('Puesto sin guarda', 'Falta un guarda en el puesto'))
     -- Nace con la causa ya terminada (private.hand_cut_after_close): no está pasando nada en el sitio. Avisa quien la sube.
     or private.alert_cause_over(new) then
    return new;
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = new.site_id;
    for u in select * from private.alert_recipients(new.company_id, new.site_id) loop
      if u is distinct from new.guard_id then
        perform private.push_enqueue(
          u, new.company_id, 'alert',
          case new.severity when 'red' then '🔴 ' else '🟠 ' end || new.title,
          coalesce(v_site || ' · ', '') || coalesce(left(case when v_site is not null and new.detail like v_site || ': %'
                                                       then substr(new.detail, length(v_site) + 3) else new.detail end, 300), ''),
          'alert:' || new.id::text || ':' || u::text,
          jsonb_build_object('site_id', new.site_id, 'alert_id', new.id, 'ring', 0, 'sev', new.severity,
                             'notice_key', 'alert:' || new.id::text),
          interval '6 hours');
      end if;
    end loop;
    perform private.ring_mark(new.id);
    perform private.alert_escalate_unreachable(new.id);
  exception when others then
    perform private.server_error('alert_notify', sqlerrm);
  end;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.case_files(p_from timestamp with time zone DEFAULT NULL::timestamp with time zone, p_to timestamp with time zone DEFAULT NULL::timestamp with time zone, p_limit integer DEFAULT 800)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(t order by t ->> 'created_at' desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'id', al.id, 'case_no', al.case_no, 'title', al.title, 'severity', al.severity, 'source', al.source,
      'created_at', al.created_at,
      'site_id', al.site_id, 'site_name', s.name,
      'guard_id', al.guard_id, 'guard_name', g.full_name,
      'case_state', al.case_state, 'case_outcome', al.case_outcome, 'fault_type', al.fault_type,
      'suggested_fault', al.suggested_fault, 'review_pending', al.review_pending,
      'case_note', al.case_note,
      'closed_at', al.closed_at, 'closed_name', al.closed_name, 'closed_role', al.closed_role,
      'escalated_at', al.escalated_at, 'escalated_auto', al.escalated_auto, 'escalated_name', al.escalated_name,
      'first_response_at', al.first_response_at, 'first_response_name', al.first_response_name,
      'first_response_role', al.first_response_role,
      -- Para decir por qué subió: lo decide una persona, o nadie la atendió (AlertReturn.needsPerson).
      'alert_return_card', case when al.case_state = 'escalated' then private.alert_return_data(al.id) end,
      'reopen_count', al.reopen_count, 'resolved_at', al.resolved_at,
      'cons_kind', c.kind, 'cons_state', c.state
    ) as t
    from public.alerts al
    left join public.sites s on s.id = al.site_id
    left join public.profiles g on g.id = al.guard_id
    left join public.case_consequences c on c.alert_id = al.id and c.state <> 'void'
                                        and (private.is_admin_of(al.company_id)
                                             or (private.user_role() = 'supervisor' and al.site_id is not null
                                                 and private.sees_site(al.site_id)))
    where al.created_at >= coalesce(p_from, now() - interval '30 days')
      and al.created_at <= coalesce(p_to, now())
      and (private.is_admin_of(al.company_id)
           or (private.user_role() = 'supervisor' and al.site_id is not null and private.sees_site(al.site_id))
           or private.monitor_company() = al.company_id)
    order by al.created_at desc
    limit least(coalesce(p_limit, 800), 2000)
  ) x
$function$;

create or replace function private.hand_cut_after_close() returns trigger
language plpgsql security definer set search_path to '' as $f$
declare
  a public.alerts%rowtype;
  v_rule record;
  v_from timestamptz := (new.power ->> 'from')::timestamptz;
  v_to timestamptz := coalesce((new.power ->> 'to')::timestamptz, new.happened_at);
  v_start timestamptz;
  v_id uuid := gen_random_uuid();
  v_ret uuid;
  v_who text;
  v_span text;
begin
  select * into v_rule from private.presence_rule('silent', new.site_id);
  if not v_rule.enabled then return null; end if; -- apagada para este sitio

  -- La última "Sin señales" cuyo silencio (del latido anterior al siguiente) se cruza con el corte que registró el teléfono.
  select x.* into a from public.alerts x
   where x.source = 'presence' and x.guard_id = new.guard_id and x.title = v_rule.title and x.created_at > now() - interval '24 hours'
     and v_from < (select min(b.received_at) from public.guard_beats b
                    where b.guard_id = new.guard_id and b.happened_at > now() - interval '3 days' and b.received_at >= x.created_at)
     and v_to > coalesce((select max(b.received_at) from public.guard_beats b
                    where b.guard_id = new.guard_id and b.happened_at > now() - interval '3 days' and b.received_at < x.created_at), '-infinity')
   order by x.created_at desc limit 1;
  -- Abierta: es el camino normal (private.alert_return_settle). Cerrada por el administrador: ya lo decidió.
  if a.id is null or a.case_state <> 'closed' or a.closed_role = 'admin'
     or exists (select 1 from public.alert_returns r where r.alert_id = a.id and r.phone_reason is not null) then
    return null;
  end if;

  select coalesce(max(b.received_at), a.created_at) into v_start from public.guard_beats b
   where b.guard_id = new.guard_id and b.happened_at > now() - interval '3 days' and b.received_at < a.created_at;
  v_span := private.return_span(a.company_id, private.alert_kind(a), v_start, new.received_at);
  v_who := case when a.closed_by is null then 'El sistema' else private.alert_role_label(a.closed_role) || coalesce(' (' || a.closed_name || ')', '') end;

  insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, severity, title, detail, related_alert_id,
                             cause_from, cause_ended_at, cause_hold)
  select v_id, a.company_id, a.site_id, a.guard_id, 'presence', md5('hand_cut|' || a.id::text)::uuid, 'orange', a.title,
         coalesce((select s.name from public.sites s where s.id = a.site_id), 'Sitio') || ': '
           || coalesce((select p.full_name from public.profiles p where p.id = a.guard_id), 'El guarda') || ' · ' || v_span
           || ' · cortado a mano. ' || v_who || ' ya la había cerrado.',
         a.id, v_start, new.received_at, true
  on conflict (source, source_id) do nothing;
  if not found then return null; end if;

  insert into public.alert_returns (alert_id, company_id, site_id, guard_id, kind, from_at, to_at, can_ask, phone_reason, phone_from,
                                    phone_to, phone_battery, phone_fails, phone_model, phone_android, phone_build, phone_at)
  values (v_id, a.company_id, a.site_id, a.guard_id, private.alert_kind(a), v_start, new.received_at, true, new.power ->> 'reason', v_from,
          (new.power ->> 'to')::timestamptz, coalesce((new.power ->> 'battery')::int, new.battery_pct), (new.power ->> 'fails')::int,
          new.phone_model, new.android, new.app_build, new.received_at)
  returning id into v_ret;
  perform private.alert_return_case(v_id, v_ret, 'a_mano',
    'Cortado a mano. ' || v_who || ' ya la había cerrado' || coalesce(' ("' || left(a.case_note, 120) || '")', '')
      || ': decida si es falta. Estuvo ' || v_span || '. El teléfono registró: ' || private.return_label(new.power ->> 'reason')
      || ', de ' || private.hora(a.company_id, v_from) || ' a ' || private.hora(a.company_id, v_to) || '.',
    '⚠ Cortado a mano: ');
  -- La vieja no se reabre, pero quien la lea sabe que siguió.
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'note',
         'El teléfono volvió después de cerrarla y registró: ' || private.return_label(new.power ->> 'reason') || '. Sigue en el caso #'
         || n.case_no || ', con el administrador.'
    from public.alerts n where n.id = v_id;
  return null;
exception when others then
  perform private.server_error('hand_cut_after_close', sqlerrm); -- el latido del guarda nunca se pierde por esto
  return null;
end $f$;
revoke all on function private.hand_cut_after_close() from public, anon, authenticated;
drop trigger if exists trg_hand_cut_after_close on public.guard_beats;
create trigger trg_hand_cut_after_close after insert on public.guard_beats
  for each row when (private.cut_by_hand(new.power ->> 'reason')) execute function private.hand_cut_after_close();
