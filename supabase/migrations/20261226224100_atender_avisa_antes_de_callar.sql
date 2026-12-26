-- Atender avisa antes de callar: la pantalla roja del teléfono le dice al servidor quién contestó, sin abrir la app
-- (docs/disenos/atender-avisa-antes-de-callar.md). Nadie gana ni pierde permisos: la puerta llama a las mismas
-- public.attend_panic y public.panic_coming, a nombre de la persona a la que le sonó la alarma.

-- ─── El secreto: una fila, hecha al azar aquí mismo. Es texto porque la copia a staging lo disfraza como texto.
create table private.panic_answer_secret (
  id boolean primary key default true check (id),
  secret text not null
);
alter table private.panic_answer_secret enable row level security;
revoke all on private.panic_answer_secret from public, anon, authenticated, service_role;
insert into private.panic_answer_secret (secret) values (encode(extensions.gen_random_bytes(32), 'hex'));

-- ─── La llave: la persona más una firma. Sirve para que ESA persona diga "voy" en ESE pánico, y para nada más.
-- Sin secreto contesta nulo.
create function private.panic_answer_key(p_event uuid, p_user uuid) returns text
language sql stable security definer set search_path to '' as $$
  select p_user::text || '.' || encode(extensions.hmac(p_event::text || ':' || p_user::text, s.secret, 'sha256'), 'hex')
    from private.panic_answer_secret s
$$;
revoke all on function private.panic_answer_key(uuid, uuid) from public, anon, authenticated, service_role;

-- ─── ¿Tiene un teléfono con la sesión abierta? Una página web abierta no cuenta.
create function private.has_live_phone(p_user uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.device_tokens d
                  where d.user_id = p_user and d.session_id is not null and d.platform = 'android')
$$;
revoke all on function private.has_live_phone(uuid) from public, anon, authenticated, service_role;

-- barrera: quita líneas de private.can_hear: si tiene un teléfono con la sesión abierta lo contesta private.has_live_phone
create or replace function private.can_hear(p_user uuid) returns boolean
language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.profiles p where p.id = p_user and p.active)
     and (private.has_live_phone(p_user)
          or exists (select 1 from public.web_listeners w
                      where w.user_id = p_user and private.web_hears(w)))
$$;

-- ─── La puerta. No tiene sesión: la llave es el permiso, como en panic_lane. p_answer: 'attend' (ATENDER) o 'coming' (VOY).
-- Contesta 'registrado', 'otro' o 'cerrado'. Todo rechazo es 42501 con el mismo texto: no dice qué parte falló.
create function public.panic_answer(p_event uuid, p_key text, p_answer text) returns jsonb
language plpgsql security definer set search_path to '' set statement_timeout = '8s' as $$
declare
  v_uid uuid;
  v_claims text := current_setting('request.jwt.claims', true);
  v_yes boolean;
  e public.panic_events%rowtype;
begin
  -- Primero la llave: a quien no la trae no se le contesta nada más.
  if p_key ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.[0-9a-f]{64}$' then
    v_uid := split_part(p_key, '.', 1)::uuid;
  end if;
  if v_uid is null or p_key is distinct from private.panic_answer_key(p_event, v_uid)
     or not exists (select 1 from public.profiles p where p.id = v_uid and p.active)
     or not private.has_live_phone(v_uid) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_answer is null or p_answer not in ('attend', 'coming') then
    raise exception 'respuesta desconocida' using errcode = '22023';
  end if;

  -- Lo mismo que hace Supabase con una sesión, solo para esta llamada: así valen las reglas y los disparadores de siempre.
  perform set_config('request.jwt.claims', json_build_object('sub', v_uid, 'role', 'authenticated')::text, true);
  if p_answer = 'attend' then
    v_yes := public.attend_panic(p_event);
  else
    v_yes := coalesce((public.panic_coming(p_event) ->> 'ok')::boolean, false);
  end if;
  perform set_config('request.jwt.claims', coalesce(v_claims, ''), true);

  select * into e from public.panic_events where id = p_event;
  if e.closed_at is not null then
    return jsonb_build_object('result', 'cerrado');
  end if;
  if not v_yes then
    return jsonb_build_object('result', 'otro', 'attended_name', coalesce(e.attended_name, 'otra persona'));
  end if;
  -- Queda dicho que contestó desde la pantalla bloqueada: una vez por cada vez que quedó atendiendo, aunque el teléfono repita.
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  select e.company_id, v_uid, 'panic_answer_locked', e.sender_id, p_event::text
   where not exists (select 1 from public.audit_log a
                      where a.company_id = e.company_id and a.action = 'panic_answer_locked' and a.actor = v_uid and a.detail = p_event::text
                        and a.at >= case when p_answer = 'attend' then e.attended_at else e.created_at end);
  return jsonb_build_object('result', 'registrado', 'sender_name', coalesce(e.sender_name, 'la persona'),
    'goes', p_answer = 'coming' or not exists (select 1 from public.alerts a where a.source = 'panic' and a.source_id = p_event and a.attend_state = 'a_distancia'));
end $$;
revoke all on function public.panic_answer(uuid, text, text) from public, service_role;
grant execute on function public.panic_answer(uuid, text, text) to anon, authenticated;

-- ─── La alarma lleva la llave. No cambia a quién le suena, cuándo ni qué dice.
-- barrera: quita líneas de private.panic_ring: el envío es el mismo, con la llave y el rol de quien la recibe (v_answer) agregados
create or replace function private.panic_ring(p_event uuid, p_reason text) returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  e public.panic_events%rowtype;
  v_off boolean;
  v_admin_due boolean;
  v_admin_now boolean := false;
  v_new boolean := false;
  v_late text;
  v_site text;
  v_where text;
  v_post text := '';
  v_lat double precision;
  v_lng double precision;
  v_at timestamptz;
  v_n int;
  v_key text;
  v_kind text;
  v_title text;
  v_body text;
  v_base jsonb;
  v_peer jsonb := '{}'::jsonb;
  v_answer jsonb := '{}'::jsonb;
  v_ttl interval;
  v_sent int := 0;
  r record;
begin
  if p_reason not in ('first', 'peers', 'escalate', 'repeat', 'reopen', 'attended', 'closed') then
    raise exception 'motivo desconocido: %', p_reason;
  end if;
  select * into e from public.panic_events where id = p_event;
  if e.id is null then return 0; end if;
  if p_reason in ('first', 'peers', 'escalate', 'repeat', 'reopen') and (e.closed_at is not null or e.attended_at is not null) then return 0; end if;
  if p_reason = 'attended' and e.attended_by is null then return 0; end if;
  if p_reason = 'closed' and e.closed_at is null then return 0; end if;
  v_off := private.panic_off_duty(e);

  -- Guarda que no está de turno. El tiempo de la administración corre desde que el SOS llegó (uno que salió tarde por falta de
  -- señal también le da esos minutos a monitoreo) o, si alguien dijo "voy" y no marcó llegada, desde que volvió a quedar sin nadie.
  v_admin_due := v_off and coalesce(e.reopened_at, e.created_at) <= now() - private.panic_off_duty_admin_after();
  -- ¿Ya le toca a los supervisores?
  if v_off and e.supervisors_at is null and p_reason in ('first', 'repeat', 'reopen', 'escalate')
     and (p_reason = 'reopen' or not private.panic_monitor_hears(e.company_id)) then
    update public.panic_events set supervisors_at = now() where id = e.id and supervisors_at is null
    returning supervisors_at into e.supervisors_at;
    v_new := true;
  end if;

  -- Primera ola: si ningún supervisor ni monitoreo tiene dónde recibir, o la empresa exige monitoreo y nadie
  -- está de turno, la administración entra desde el primer segundo. El de un guarda que no está de turno sube además
  -- cuando pasa su tiempo sin atender.
  if e.escalated_at is null
     and (v_admin_due and p_reason in ('first', 'repeat', 'escalate')
          or (p_reason in ('first', 'repeat') or (v_off and p_reason in ('reopen', 'escalate')))
             and (not exists (select 1 from private.panic_audience(e.id, 'first', 'cadena') a where private.can_hear(a.user_id))
                  or (not v_off
                      and coalesce((select c.monitoring_required from public.companies c where c.id = e.company_id), false)
                      and not exists (select 1 from public.panic_monitor_ids(e.company_id) m where m.on_duty)))) then
    update public.panic_events set escalated_at = now() where id = e.id and escalated_at is null
    returning escalated_at into e.escalated_at;
    v_admin_now := v_off;
    v_new := true;
    -- El caso de uno que se reabrió pasa a la administración en este momento, no antes.
    if v_off and e.reopen_count > 0 then
      perform private.panic_case_to_admin(e.id, case when v_admin_due then 'La ayuda no marcó llegada y nadie más lo atendió en '
        || extract(epoch from private.panic_off_duty_admin_after())::int / 60 || ' minutos.'
        else 'La ayuda no marcó llegada y no hay supervisores ni monitoreo conectados.' end);
    end if;
  end if;
  -- 'escalate' de un guarda que no está de turno lo pregunta el reloj en cada pasada: solo suena si hay alguien nuevo.
  if v_off and p_reason = 'escalate' and not v_new then return 0; end if;
  -- Lo que se lee cuando ya se cumplió el tiempo de la administración.
  if v_admin_now and v_admin_due then
    v_late := case when e.reopen_count > 0 then 'La ayuda no marcó llegada y nadie más lo atendió en ' else 'Nadie lo atendió en ' end
      || extract(epoch from private.panic_off_duty_admin_after())::int / 60 || ' minutos. Abra la app.';
  end if;

  v_site := private.panic_place(e);
  -- "No está de turno" ya lo dice el título de ese pánico: no se repite.
  v_where := case when v_off then '' else ' · ' || v_site end;
  if p_reason in ('first', 'repeat', 'reopen') then
    v_n := private.ring_mark(e.id);
    v_key := 'panic:' || e.id::text || ':' || v_n;
    v_kind := 'panic';
    v_ttl := interval '15 minutes';
    v_title := '🚨 ' || private.panic_title(e) || v_where;
    v_body := case p_reason when 'first' then 'Presionó el botón de pánico. Abra la app.'
                            when 'reopen' then 'La ayuda no marcó llegada. Vuelve a sonar.'
                            else coalesce(v_late, 'Sigue sin atender. Abra la app.') end;
  elsif p_reason = 'peers' then
    -- Los compañeros de la primera ola: la misma sirena y el mismo número de vez que ya sonó a la cadena (no cuenta
    -- como una vez más). Si la cadena todavía no sonó, no hay nada que completar.
    select g.ring_count into v_n from private.alarm_rings g where g.subject_id = e.id;
    if v_n is null then return 0; end if;
    v_key := 'panic:' || e.id::text || ':' || v_n;
    v_kind := 'panic';
    v_ttl := interval '15 minutes';
    v_title := '🚨 ' || private.panic_title(e) || v_where;
    v_body := 'Presionó el botón de pánico. Abra la app.';
  elsif p_reason = 'escalate' then
    v_n := coalesce((select g.ring_count from private.alarm_rings g where g.subject_id = e.id), 0);
    v_key := 'panic_esc:' || e.id::text || ':' || e.reopen_count;
    v_kind := 'panic';
    v_ttl := interval '15 minutes';
    v_title := '🚨 ' || private.panic_title(e) || ', sin atender' || v_where;
    -- El que salió tarde por falta de señal: "llegó hasta ahora" solo si ya venía vencido cuando entró (sube apenas llega). Si se
    -- atrasó menos, ya sonó a alguien y nadie lo atendió: eso es lo que hay que decir, sin contar 2 minutos que no han pasado.
    v_body := coalesce(v_late, case
      when e.created_at >= e.happened_at + interval '2 minutes' and e.created_at > now() - interval '2 minutes'
      then 'Lo apretó a las ' || private.hora(e.company_id, e.happened_at) || ' y llegó hasta ahora. Abra la app.'
      when e.happened_at < e.created_at and e.created_at > now() - interval '2 minutes'
      then 'Lo apretó a las ' || private.hora(e.company_id, e.happened_at) || ' y nadie lo ha atendido. Abra la app.'
      when v_off then 'Nadie lo ha atendido y no hay nadie de monitoreo conectado. Abra la app.'
      else 'Nadie lo atendió en 2 minutos. Abra la app.' end);
  elsif p_reason = 'attended' then
    v_key := 'panic_att:' || e.id::text || ':' || e.reopen_count;
    v_kind := 'panic_attended';
    v_ttl := interval '1 hour';
    v_title := 'Pánico atendido';
    v_body := coalesce(e.attended_name, 'Otra persona') || ' lo está atendiendo.';
  else
    v_key := 'panic_closed:' || e.id::text;
    v_kind := 'panic_closed';
    v_ttl := interval '1 hour';
    v_title := 'Pánico cerrado';
    v_body := '';
  end if;

  v_base := case v_kind
    when 'panic' then jsonb_build_object('event_id', e.id, 'site_id', e.site_id, 'ring', v_n,
                        'sender_name', coalesce(e.sender_name, 'Alguien'), 'site_name', v_site,
                        'sender_phone', coalesce(e.sender_phone, ''))
    when 'panic_attended' then jsonb_build_object('event_id', e.id, 'attended_name', coalesce(e.attended_name, 'Otra persona'))
    else jsonb_build_object('event_id', e.id) end;

  -- Compañeros: puesto de quien lo activó y su última ubicación (la del pánico o, sin GPS, la del último latido).
  if v_kind = 'panic' and e.sender_role = 'guard' then
    select coalesce(po.name, '') into v_post from public.site_posts po where po.id = e.post_id;
    v_lat := e.lat; v_lng := e.lng; v_at := e.happened_at;
    if v_lat is null or v_lng is null then
      select gp.lat, gp.lng, gp.happened_at into v_lat, v_lng, v_at
        from public.guard_presence gp where gp.guard_id = e.sender_id and gp.lat is not null and gp.lng is not null;
    end if;
    v_peer := jsonb_build_object('peer', '1', 'post_name', coalesce(v_post, ''),
                                 'lat', coalesce(v_lat::text, ''), 'lng', coalesce(v_lng::text, ''),
                                 'pos_at', coalesce(to_jsonb(v_at) #>> '{}', ''));
  end if;

  -- Atendido o cerrado: la sirena que todavía no se entregó ya no debe salir (un reintento la encendería en un
  -- teléfono después del "atendido" y nada la apagaría). Se da por vencida y queda dicho por qué.
  if p_reason in ('attended', 'closed') then
    update public.push_outbox o
       set expires_at = now(), last_error = 'ya no hizo falta: se atendió antes de entregarlo'
     where o.subject_id = e.id and o.kind = 'panic' and o.sent_at is null and o.web_heard_at is null
       and o.expires_at > now();
  end if;

  -- Primera ola en dos tiempos: 'first' = la cadena (supervisores, monitoreo y, si ya subió, la administración);
  -- 'peers' = los compañeros del sitio, que es lo caro de calcular. Las demás veces suena a todos juntos.
  for r in select * from private.panic_audience(e.id, case p_reason when 'peers' then 'first' else p_reason end,
                                                case p_reason when 'first' then 'cadena' when 'peers' then 'companeros'
                                                              else 'todos' end) loop
    -- Con qué contesta desde la pantalla bloqueada y su rol (solo para el texto). La alarma nunca depende de esto: si algo
    -- falla sale igual, con los dos vacíos, y esa pantalla manda a abrir la app.
    if v_kind = 'panic' then
      begin
        v_answer := jsonb_build_object('answer_key', coalesce(private.panic_answer_key(e.id, r.user_id), ''),
          'answer_role', coalesce((select p.role::text from public.profiles p where p.id = r.user_id), ''));
      exception when others then
        v_answer := jsonb_build_object('answer_key', '', 'answer_role', '');
        raise warning 'panic_ring, sin llave: %', sqlerrm;
      end;
    end if;
    perform private.push_enqueue(r.user_id, e.company_id, v_kind, v_title, v_body, v_key || ':' || r.user_id::text,
      case when r.peer then v_base || v_peer else v_base end || v_answer, v_ttl);
    v_sent := v_sent + 1;
  end loop;
  if p_reason = 'first' then
    update public.panic_events set push_sent_at = now() where id = e.id and push_sent_at is null;
  end if;
  return v_sent;
end $$;
