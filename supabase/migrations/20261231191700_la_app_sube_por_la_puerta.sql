-- La app sube todo por la puerta (docs/disenos/la-app-sube-por-la-puerta.md, regla base 33): lo que la base decide por todos los teléfonos.
-- Qué pasa con lo que va detrás de otra anotación: private.note_after. Qué se entrega por quien se cambió y se fue: private.note_left_post.
-- Un cambio de puesto que se quedó atrás: public.rotate_post.
set local check_function_bodies = off;

alter table private.note_inbox add column after_id uuid, add column result jsonb, add column rang boolean;
comment on column private.note_inbox.after_id is 'Detrás de cuál va. De qué manera lo dice private.note_kinds y qué le pasa, private.note_after.';
comment on column private.note_inbox.result is 'El detalle de la respuesta, para contestar lo mismo si el teléfono la repite.';
comment on column private.note_inbox.rang is 'Si al no aceptarla se le avisó al supervisor: la pantalla del guarda solo dice que ya tiene el aviso cuando es cierto.';
create index note_inbox_after_idx on private.note_inbox (after_id) where after_id is not null;

-- ───────────────────────── 1. Las clases ─────────────────────────
drop function private.note_kinds();
create function private.note_kinds() returns table(kind text, grp text, roles text[], tells boolean, bucket text, moves text[], behind text)
language sql immutable set search_path = ''
as $$
  -- grp: con qué lista de respuestas se lee. tells: si un "no" le avisa al supervisor, como hoy. bucket: si lleva foto, en qué carpeta.
  -- moves: con qué p_kind pide entrar o moverse de un puesto; vacío entre comillas, siempre.
  -- behind: si va detrás de otra, de qué manera (private.note_after): cuelga de ella, necesita que haya entrado, o solo guarda el orden.
  select v.kind, v.grp, v.roles, v.tells, v.bucket, v.moves, v.behind from (values
    ('verification',       'guarda', '{guard}'::text[], true,  null::text, '{shift_start}'::text[], null::text),
    ('handover',           'guarda', '{guard}', true,  null, '{reception,delivery}', 'orden'),
    ('rotate',             'guarda', '{guard}', true,  null, '{""}', 'orden'),
    ('entry',              'guarda', '{guard}', true,  null, null, null),
    ('exit',               'guarda', '{guard}', true,  null, null, 'necesita'),
    ('log',                'guarda', '{guard}', true,  null, null, null),
    ('incident',           'guarda', '{guard}', true,  null, null, null),
    ('evidence',           'guarda', '{guard}', false, null, null, 'cuelga'),
    ('patrol_scan',        'guarda', '{guard}', true,  null, null, 'necesita'),
    ('report_cannot',      'guarda', '{guard}', true,  null, null, null),
    ('alert_reply',        'guarda', '{guard}', true,  null, null, null),
    ('fault_reply',        'guarda', '{guard}', true,  null, null, null),
    ('return_answer',      'guarda', '{guard}', true,  null, null, null),
    ('consequence_answer', 'guarda', '{guard}', true,  null, null, null),
    ('clock_jump',         'guarda', '{guard}', true,  null, null, null),
    ('photo',              'guarda', '{guard}', true,  'visitor_docs', null, 'cuelga'),
    ('log_photo',          'guarda', '{guard}', true,  'incident_photos', null, 'cuelga'),
    ('verif_photo',        'guarda', '{guard}', true,  'incident_photos', null, 'cuelga'),
    ('report',             'guarda', '{guard}', true,  'photo_reports', null, null),
    ('patrol_photo',       'guarda', '{guard}', true,  'patrol_photos', null, 'necesita'),
    ('gate_entry',         'guarda', '{gate}',  false, null, null, null),
    ('gate_exit',          'guarda', '{gate}',  false, null, null, 'necesita'),
    ('gate_photo',         'guarda', '{gate}',  false, 'visitor_docs', null, 'cuelga'),
    ('no_entry',           'guarda', '{guard}', false, null, null, null),
    ('cover_arrive',       'cubrir', '{guard,supervisor,company_admin}', false, null, null, null),
    ('cover_cant',         'cubrir', '{guard,supervisor,company_admin}', false, null, null, null),
    ('cover_delay',        'cubrir', '{guard,supervisor,company_admin}', false, null, null, null),
    ('cover_off_close',    'cubrir', '{guard,supervisor,company_admin}', false, null, null, null),
    ('cover_photo',        'cubrir', '{guard,supervisor,company_admin}', false, 'incident_photos', null, 'cuelga')
  ) v(kind, grp, roles, tells, bucket, moves, behind)
$$;
comment on function private.note_kinds is 'Única lista de lo que se puede guardar para después, con quién puede mandar cada cosa.';

-- barrera: quita líneas de private.note_do: si el archivo de la foto llegó se mira una sola vez, al principio y para todas las clases que llevan foto.
drop function private.note_do(text, jsonb, timestamptz, jsonb, uuid, text, text);
create function private.note_do(p_kind text, p_data jsonb, p_said timestamptz, p_clock jsonb, p_phone_key uuid, p_bucket text, p_path text, p_hangs boolean default false) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  d constant jsonb := p_data;
  v_phone constant uuid := coalesce(p_phone_key, (d ->> 'p_phone_key')::uuid);
  v_out jsonb;
begin
  -- El teléfono manda la anotación de una foto cuando ya terminó con el archivo. Si no está, no va a llegar: es un "no" para siempre (FOTO1).
  if p_bucket is not null and not exists (select 1 from storage.objects f where f.bucket_id = p_bucket and f.name = p_path) then
    raise exception '%', case p_kind when 'cover_photo' then 'la foto de su llegada no llegó al sistema y ya no está en el teléfono. Su llegada sí quedó guardada. No tiene que hacer nada'
      when 'report' then 'la foto no llegó al sistema y ya no está en el teléfono. Si todavía se la piden, tómela otra vez'
      else 'la foto no llegó al sistema y ya no está en el teléfono' end using errcode = 'FOTO1';
  end if;
  case p_kind
  -- Lo que cuelga de otro registro (private.note_kinds): ninguna de éstas toma un puesto, un turno ni a la persona.
  when 'evidence' then
    v_out := to_jsonb(public.record_location_evidence((d ->> 'p_id')::uuid, d ->> 'p_kind', (d ->> 'p_ref_id')::uuid, (d ->> 'p_site_id')::uuid, (d ->> 'p_lat')::float8, (d ->> 'p_lng')::float8,
      (d ->> 'p_accuracy_m')::real, (d ->> 'p_is_mocked')::boolean, p_said));
  when 'photo' then perform public.set_entry_photo((d ->> 'entry_id')::uuid, p_path);
  when 'gate_photo' then perform public.gate_set_entry_photo((d ->> 'entry_id')::uuid, p_path);
  when 'log_photo' then perform public.set_log_photo((d ->> 'p_log_id')::uuid, p_path);
  when 'verif_photo', 'cover_photo' then null;  -- su ruta ya quedó escrita con el inicio o la llegada: solo faltaba que el archivo esté
  else
    -- p_hangs: entra en la misma llamada que su registro, con los candados de él ya tomados. Por eso ahí no se acepta nada más.
    if p_hangs then raise exception 'esa clase no cuelga de otra' using errcode = '22023'; end if;
    case p_kind
    when 'verification' then
      select to_jsonb(r) into v_out from public.record_verification((d ->> 'p_client_id')::uuid, (d ->> 'p_site_id')::uuid, (d ->> 'p_device_id')::uuid, d ->> 'p_kind', d ->> 'p_method',
        (d ->> 'p_face_score')::real, (d ->> 'p_matched_guard_id')::uuid, (d ->> 'p_lat')::float8, (d ->> 'p_lng')::float8, d ->> 'p_fallback_reason', d ->> 'p_photo_path',
        p_said, v_phone, (d ->> 'p_accuracy_m')::real, nullif(d -> 'p_entry', 'null'), p_clock) r;
    when 'handover' then
      select to_jsonb(r) into v_out from public.record_handover((d ->> 'p_client_id')::uuid, (d ->> 'p_post_id')::uuid, d ->> 'p_kind', nullif(d -> 'p_items', 'null'), d ->> 'p_note',
        (d ->> 'p_device_id')::uuid, (d ->> 'p_shift_id')::uuid, coalesce((d ->> 'p_orders_seen')::boolean, false), (d ->> 'p_lat')::float8, (d ->> 'p_lng')::float8, p_said, v_phone, p_clock) r;
    when 'rotate' then
      v_out := public.rotate_post((d ->> 'p_client_id')::uuid, (d ->> 'p_from_post')::uuid, nullif(d -> 'p_from_items', 'null'), (d ->> 'p_to_post')::uuid, nullif(d -> 'p_to_items', 'null'),
        coalesce((d ->> 'p_orders_seen')::boolean, false), (d ->> 'p_shift_id')::uuid, (d ->> 'p_lat')::float8, (d ->> 'p_lng')::float8, p_said, p_clock);
    when 'entry' then
      v_out := to_jsonb(public.register_entry((d ->> 'p_id')::uuid, (d ->> 'p_site_id')::uuid, (d ->> 'p_post_id')::uuid, d -> 'p_data', p_said, (d ->> 'p_device_id')::uuid));
    when 'exit' then perform public.register_exit((d ->> 'p_id')::uuid, p_said, (d ->> 'p_device_id')::uuid);
    when 'log' then
      v_out := to_jsonb(public.add_log_entry((d ->> 'p_id')::uuid, (d ->> 'p_site_id')::uuid, (d ->> 'p_post_id')::uuid, d ->> 'p_category', d ->> 'p_body', p_said, (d ->> 'p_device_id')::uuid));
    when 'incident' then
      v_out := to_jsonb(public.submit_incident_report((d ->> 'p_id')::uuid, (d ->> 'p_site_id')::uuid, (d ->> 'p_panic_id')::uuid, d -> 'p_data', p_said));
    when 'patrol_scan' then
      v_out := public.patrol_scan((d ->> 'p_id')::uuid, d ->> 'p_code', (d ->> 'p_lat')::float8, (d ->> 'p_lng')::float8, p_said, (d ->> 'p_device_id')::uuid, (d ->> 'p_accuracy_m')::real, (d ->> 'p_is_mocked')::boolean);
    when 'report_cannot' then v_out := public.photo_cannot_leave((d ->> 'p_task')::uuid, d ->> 'p_note', p_said);
    when 'alert_reply' then v_out := public.alert_reply((d ->> 'p_alert_id')::uuid, d ->> 'p_body', (d ->> 'p_id')::uuid);
    when 'fault_reply' then perform public.fault_reply((d ->> 'p_alert_id')::uuid, d ->> 'p_body', (d ->> 'p_id')::uuid);
    when 'return_answer' then v_out := public.guard_return_answer((d ->> 'p_alert')::uuid, d ->> 'p_reason', d ->> 'p_note', p_said);
    when 'consequence_answer' then perform public.case_consequence_answer((d ->> 'p_alert_id')::uuid, d ->> 'p_action', d ->> 'p_comment', (d ->> 'p_id')::uuid);
    when 'clock_jump' then v_out := to_jsonb(public.report_clock_jump((d ->> 'p_id')::uuid, (d ->> 'p_since')::timestamptz, (d ->> 'p_offset_s')::int));
    when 'gate_entry' then v_out := to_jsonb(public.gate_register_entry((d ->> 'p_id')::uuid, d -> 'p_data', (d ->> 'p_session_id')::uuid, p_said));
    when 'gate_exit' then perform public.gate_register_exit((d ->> 'p_id')::uuid, (d ->> 'p_session_id')::uuid, p_said);
    when 'report' then
      v_out := public.photo_submit((d ->> 'p_task')::uuid, (d ->> 'p_lat')::float8, (d ->> 'p_lng')::float8, d ->> 'p_issue', p_said, (d ->> 'p_device_id')::uuid);
    when 'patrol_photo' then
      v_out := public.patrol_photo((d ->> 'p_id')::uuid, (d ->> 'p_point')::uuid, (d ->> 'p_lat')::float8, (d ->> 'p_lng')::float8, p_said, (d ->> 'p_device_id')::uuid, (d ->> 'p_accuracy_m')::real, (d ->> 'p_is_mocked')::boolean);
    when 'cover_arrive' then
      v_out := public.shift_cover_arrive((d ->> 'p_shift')::uuid, (d ->> 'p_lat')::float8, (d ->> 'p_lng')::float8, (d ->> 'p_accuracy_m')::real, (d ->> 'p_is_mocked')::boolean, coalesce(d ->> 'p_ticket', ''),
        nullif(d -> 'p_entry', 'null') || jsonb_build_object('at', p_said), p_clock);
    when 'no_entry' then
      v_out := public.guard_no_entry((d ->> 'p_client_id')::uuid, (d ->> 'p_site_id')::uuid, (d ->> 'p_lat')::float8, (d ->> 'p_lng')::float8, (d ->> 'p_accuracy_m')::real, p_said, p_clock, nullif(d -> 'p_entry', 'null'));
    when 'cover_off_close' then perform public.my_cover_off_close((d ->> 'p_event')::uuid);
    when 'cover_cant' then v_out := public.cover_cant_arrive((d ->> 'p_shift')::uuid, d ->> 'p_reason', d ->> 'p_note', p_said, p_clock);
    when 'cover_delay' then v_out := public.cover_delay((d ->> 'p_id')::uuid, (d ->> 'p_shift')::uuid, (d ->> 'p_eta')::timestamptz, d ->> 'p_note', p_said, p_clock);
    end case;
  end case;
  return v_out;
end $$;
comment on function private.note_do is 'Llama a la función de siempre de cada clase de private.note_kinds. No decide nada.';

create or replace function private.note_verdict(p_group text, p_code text, p_result jsonb default null, p_now boolean default false, p_door text default null,
  out answer text, out rings boolean)
language sql immutable set search_path = ''
as $$
  -- p_door: lo que la puerta ya decidió sin preguntarle a la base. p_now: pide entrar o moverse de un puesto en el momento y con señal; esa persona
  -- está ahí y lee por qué no. Respuesta nula: no es de esta anotación, falla la llamada entera.
  select v.a, case when p_door is not null then p_door = 'no_aplicada'
                   else p_group = 'guarda' and v.a in ('no_aplicada', 'por_revisar') and p_code not in ('42501', 'P0001') end
    from (select case
      when p_door is not null then p_door
      when p_code is null and p_group = 'cubrir' and p_result ->> 'need_key' = 'true' then 'espera'
      when p_code is null and p_group = 'cubrir' and p_result ->> 'ok' = 'false' then 'no_aplicada'
      when p_code is null then 'aplicada'
      when left(p_code, 2) in ('08', '25', '53', '57', '58') then null
      when p_code = 'FOTO1' then 'no_aplicada'
      when p_group = 'cubrir' then case when p_code in ('42501', 'P0001', '22023', '22P02', '23503') then 'no_aplicada' else 'otra_vez' end
      when p_code not in ('42501', 'P0001', '22023', '22P02', '23503', '23505', '23514') then 'otra_vez'
      when p_now then 'no_aplicada'
      else 'por_revisar' end as a) v
$$;

-- ───────────────────────── 2. Lo que va detrás de otra ─────────────────────────
create function private.note_after(p_note private.note_inbox, p_apply boolean default false, out answer text, out reason text, out prev private.note_inbox)
language plpgsql security definer set search_path = ''
as $$
declare
  v_how text := (select k.behind from private.note_kinds() k where k.kind = p_note.kind);
begin
  -- No decide quién puede hacer nada: solo si a ésta le toca ya (vacío), si espera, o si corre la misma suerte. p_apply: alguien tocó "Aplicar".
  if v_how is null or p_note.after_id is null then return; end if;
  -- Al llegar se toma la de antes: si la están aplicando en este momento, primero termina, y así lo que le cuelga no se queda solo.
  if p_apply then
    select n.* into prev from private.note_inbox n where n.id = p_note.after_id and n.person_id = p_note.person_id;
  else
    select n.* into prev from private.note_inbox n where n.id = p_note.after_id and n.person_id = p_note.person_id for share;
  end if;
  if prev.id is null or prev.answer = 'aplicada' then return; end if;
  answer := case
    when prev.answer = 'no_aplicada' then case when v_how = 'cuelga' then 'no_aplicada' end
    when prev.answer = 'por_revisar' then case
      when v_how = 'cuelga' then 'por_revisar'
      when prev.resolved_at is not null then null                       -- se dejó sin aplicar: queda suelta
      when v_how = 'necesita' or p_apply then 'por_revisar' end         -- al llegar, el orden ya lo puso quien lo hizo; al aplicar lo pone un dedo
    else 'espera' end;
  reason := case answer when 'no_aplicada' then 'su registro no se aceptó' when 'por_revisar' then 'va detrás de otro registro por revisar' when 'espera' then 'espera al registro anterior' end;
end $$;
comment on function private.note_after is 'Única que dice qué pasa con una anotación que va detrás de otra: le toca, espera o corre la misma suerte.';

drop function private.note_run(private.note_inbox, jsonb, text, text, boolean);
create function private.note_run(p_note private.note_inbox, p_kind text, p_data jsonb, p_door text default null, p_why text default null, p_send boolean default true, p_alert uuid default null, p_hangs boolean default false,
  out answer text, out reason text, out code text, out result jsonb, out failed_at timestamptz, out told boolean, out rang boolean)
language plpgsql security definer set search_path = ''
as $$
declare
  v_claims text := current_setting('request.jwt.claims', true);
  v_as_owner boolean := (select auth.uid()) is distinct from p_note.person_id;
  t record;
  v record;
begin
  select k.* into t from private.note_kinds() k where k.kind = p_kind;
  rang := false; reason := p_why; failed_at := p_note.first_failed_at; told := p_note.told_failing;
  -- Entra como esa persona, solo mientras dura: así valen las reglas y los disparadores de siempre.
  if v_as_owner then
    perform set_config('request.jwt.claims', json_build_object('sub', p_note.person_id, 'role', 'authenticated')::text, true);
  end if;
  if p_door is null then
    perform set_config('saas.note', p_note.id::text, true);
    begin
      result := private.note_do(p_kind, p_data, p_note.said_at, p_note.clock, p_note.phone_key, p_note.photo_bucket, p_note.photo_path, p_hangs);
    exception when others then
      get stacked diagnostics code = returned_sqlstate, reason = message_text;
      if (select x.answer from private.note_verdict(t.grp, code) x) is null then raise; end if;
    end;
    perform set_config('saas.note', '', true);
    if code is null and t.grp = 'cubrir' then reason := result ->> 'message'; end if;
  end if;
  -- "En el momento" es la primera respuesta: si ya había fallado antes, esa persona no está esperando frente a la pantalla.
  select x.answer, coalesce(x.rings, false) as rings into v from private.note_verdict(t.grp, code, result,
    p_send and p_note.tries = 0 and not p_note.late and coalesce(coalesce(p_data ->> 'p_kind', '') = any (t.moves), false), p_door) x;
  answer := v.answer;
  if answer = 'otra_vez' then failed_at := coalesce(failed_at, now()); end if;

  -- Los avisos de hoy, a nombre de su dueño. Aplicarla después no avisa: quien la toca está leyendo la respuesta.
  if p_send and coalesce(t.tells, false) then
    if answer = 'aplicada' and told then
      -- Los candados de lo que acaba de entrar siguen tomados. Si alguien tiene ese aviso, no se le espera: falla la llamada entera y el teléfono la
      -- repite. Así, si dos se cruzan, la que cede es siempre ésta y nunca el pánico ni quien atiende el aviso.
      perform 1 from public.alerts a where a.id = private.op_retry_alert(p_note.id) for no key update nowait;
      perform public.report_op_saved(p_note.id, now());
    -- p_alert: algo que la base hizo por esa persona. Si no entra se avisa siempre, con su propio identificador: el de la anotación ya puede tener su aviso.
    elsif v.rings or p_alert is not null and answer in ('no_aplicada', 'por_revisar') or p_alert is null and answer = 'otra_vez' and not told and now() >= failed_at + interval '10 minutes' then
      begin
        rang := public.report_rejected_op(coalesce(p_alert, p_note.id), p_note.site_id, p_kind, p_data ->> '_label',
          case when answer = 'otra_vez' then 'el servidor no lo ha podido guardar; el teléfono lo sigue intentando' else reason end, p_note.said_at, answer = 'otra_vez') is not null;
      exception when insufficient_privilege or invalid_parameter_value then
        null;  -- ya no está en ese sitio: no hay a quién avisarle, como hoy
      end;
      told := told or answer = 'otra_vez';
    end if;
  end if;
  if v_as_owner then perform set_config('request.jwt.claims', coalesce(v_claims, '{}'), true); end if;
end $$;
comment on function private.note_run is 'Única que guarda una anotación a nombre de su dueño, con su hora y por las mismas reglas, y que avisa si no entró. La usan la puerta (public.note_send), "Aplicar" (public.note_apply) y private.note_left_post.';

create function private.note_left_from(p_note private.note_inbox, p_data jsonb) returns private.note_inbox
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_mine uuid := private.try_uuid(p_data ->> 'p_post_id');
  v_from uuid;
  v_next uuid := p_note.after_id;
  v_seen uuid[] := '{}';
  n private.note_inbox%rowtype;
begin
  -- Entrega un puesto (se va) y antes hubo cambios que siguen por revisar: el sistema todavía le tiene aquél de donde salió alguno (R7). Cuál es ese cambio.
  -- Solo mira: no toma nada. Vacío: no hay nada que entregar, o ya se hizo.
  if p_note.kind <> 'handover' or p_data ->> 'p_kind' is distinct from 'delivery' then return null; end if;
  loop
    exit when v_next is null or v_next = any (v_seen);
    v_seen := v_seen || v_next;
    select x.* into n from private.note_inbox x where x.id = v_next and x.person_id = p_note.person_id and x.kind = 'rotate' and x.answer = 'por_revisar';
    exit when not found;
    v_from := private.try_uuid(n.body ->> 'p_from_post');
    if v_from is distinct from v_mine and exists (select 1 from private.post_people(v_from) o where o.guard_id = p_note.person_id and o.reception_id is not null) then return n; end if;
    v_next := n.after_id;
  end loop;
  return null;
end $$;
comment on function private.note_left_from is 'Única que dice si el sistema todavía le tiene a alguien el puesto de donde salió, y por cuál cambio. Solo mira; lo entrega private.note_left_post.';

create function private.note_left_post(p_note private.note_inbox, p_data jsonb, p_move private.note_inbox,
  out answer text, out reason text, out code text, out result jsonb, out failed_at timestamptz, out told boolean, out rang boolean)
language plpgsql security definer set search_path = ''
as $$
declare
  v_from uuid := private.try_uuid(p_move.body ->> 'p_from_post');
  m private.note_inbox%rowtype := p_move;
  r record;
  v_code text;
  v_why text;
begin
  -- Las dos entregas de quien se fue: primero la del puesto de donde salió, con la revisión y la hora de ese cambio, y después la que llegó. Los dos puestos se
  -- toman juntos y antes de tocar nada, como en un cambio (public.rotate_post). Si la primera falla, la que llegó no se intenta y el teléfono repite.
  begin
    perform private.post_move_lock(p_note.person_id, array[v_from, private.try_uuid(p_data ->> 'p_post_id')]);
    -- Ya con el candado en la mano: pudo entregarlo mientras tanto.
    if exists (select 1 from private.post_people(v_from) o where o.guard_id = p_note.person_id and o.reception_id is not null) then
      -- Es el cambio, guardado como entrega: la anotación en curso sigue siendo él, y de ahí sale la hora.
      -- Empieza de cero: un "Todavía no se guarda" es del cambio, que sigue por revisar, y no se cierra porque entre esta entrega.
      m.told_failing := false; m.first_failed_at := null;
      select x.* into r from private.note_run(m, 'handover', jsonb_build_object('p_client_id', m.body -> 'p_client_id', 'p_post_id', v_from, 'p_kind', 'delivery', 'p_items', m.body -> 'p_from_items',
        'p_shift_id', m.body -> 'p_shift_id', '_label', 'Entrega del puesto anterior'), p_alert => md5(m.id::text || '|left')::uuid) x;
      if r.answer = 'otra_vez' then
        select x.* into answer, reason, code, result, failed_at, told, rang from private.note_run(p_note, 'handover', p_data, 'otra_vez', r.reason) x;
        return;
      end if;
    end if;
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate, v_why = message_text;
    if (select v.answer from private.note_verdict('guarda', v_code) v) is null then raise; end if;
    select x.* into answer, reason, code, result, failed_at, told, rang from private.note_run(p_note, 'handover', p_data, 'otra_vez', v_why) x;
    return;
  end;
  select x.* into answer, reason, code, result, failed_at, told, rang from private.note_run(p_note, 'handover', p_data) x;
end $$;
comment on function private.note_left_post is 'Única que entrega el puesto que el sistema le tenía a quien se cambió, no le entró el cambio y se fue.';

-- ───────────────────────── 3. La puerta ─────────────────────────
create or replace function private.note_open(p_id uuid, p_kind text, p_data jsonb, p_said timestamptz, p_clock jsonb, p_key text, p_owner uuid,
  out answer text, out reason text, out wait_s int, out done boolean, out note private.note_inbox, out phone_key uuid)
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_person uuid;
  v_company uuid;
  v_role text;
  v_hash text;
  v_when timestamptz;
  o record;
  h record;
  t record;
  v_path text;
  v_works boolean := exists (select 1 from private.note_kinds() k where private.user_role()::text = any (k.roles));  -- usa la app para trabajar
  v_long boolean := coalesce(pg_column_size(p_data), 0) + coalesce(pg_column_size(p_clock), 0) > 32768;
begin
  done := false;
  -- 1. De quién es.
  if p_key is not null then
    select * into o from private.note_key_owner(p_key, p_clock => p_clock);
    if o.answer <> 'vale' then answer := 'espera'; reason := 'espera a que entre su dueño'; return; end if;
    v_uid := null; v_person := o.person_id; v_company := o.company_id; phone_key := o.phone_key; v_hash := o.key_hash;
  elsif v_uid is null then
    raise exception 'no autorizado' using errcode = '42501';
  else
    v_person := coalesce(p_owner, v_uid);
    v_company := coalesce(private.user_company(), (select (private.gate_device()).company_id));
    -- Lo de otra persona solo lo entrega quien usa la app para trabajar, y de su misma empresa.
    -- Un cliente o un condómino tampoco deja nada a su propio nombre. La garita no tiene perfil: entrega solo lo suyo.
    if v_person <> v_uid and not (v_works and exists (select 1 from public.profiles p where p.id = v_person and p.company_id = v_company))
       or private.user_role() is not null and not v_works then
      v_company := null;
    end if;
    if v_company is null then answer := 'espera'; reason := 'no autorizado'; return; end if;
    -- Lo de otra persona se recibe 48 horas después del toque; antes no se escribe nada.
    v_when := (select n.said from private.note_hour(p_said, p_clock) n);
    if v_person <> v_uid and v_when > now() - interval '48 hours' then
      answer := 'espera'; reason := 'espera a que entre su dueño'; return;
    end if;
  end if;
  -- El tope de un día: 1,000 con una misma llave, o 1,000 de otras personas entregadas por alguien.
  if (select count(*) from private.note_inbox n where n.key_hash = v_hash and n.arrived_at > now() - interval '24 hours' and n.id <> p_id) >= 1000
     or v_person <> v_uid and (select count(*) from private.note_inbox n where n.delivered_by = v_uid and n.arrived_at > now() - interval '24 hours' and n.id <> p_id) >= 1000 then
    answer := 'espera'; reason := 'ya entraron demasiadas hoy'; return;
  end if;
  if p_id is null or p_said is null or p_data is null then
    raise exception 'falta el identificador, la hora o lo anotado' using errcode = '22023';
  end if;
  -- 2. Qué es y si ese rol puede.
  select coalesce((select p.role::text from public.profiles p where p.id = v_person), 'gate') into v_role;
  select k.* into t from private.note_kinds() k where k.kind = p_kind and v_role = any (k.roles);
  -- 3. Hay lugar.
  if not private.note_turn(v_company) then
    answer := 'otra_vez'; reason := 'hay muchas subiendo a la vez'; wait_s := 5 + floor(random() * 16)::int; return;
  end if;
  -- 4. Ya estaba. Con qué llave vino o quién lo entregó se escribe al crear el renglón, y así cuenta en el tope aunque después no se acepte.
  insert into private.note_inbox as n (id, person_id, company_id, kind, said_at, clock, key_hash, delivered_by, site_id, phone_key, after_id, told_failing)
  values (p_id, v_person, v_company, left(p_kind, 40), p_said, case when not v_long then p_clock end, v_hash, case when v_uid <> v_person then v_uid end,
          private.note_site(p_data, v_person, v_company), coalesce(note_open.phone_key, private.try_uuid(p_data ->> 'p_phone_key')), nullif(private.try_uuid(p_data ->> '_after'), p_id),
          -- La app anterior ya había avisado que no lograba guardarla.
          coalesce(p_data -> '_told' = 'true', false))
  on conflict (id) do update set key_hash = excluded.key_hash, delivered_by = excluded.delivered_by
   where n.person_id = excluded.person_id and coalesce(n.answer, 'espera') not in ('aplicada', 'no_aplicada', 'por_revisar');
  select * into note from private.note_inbox n where n.id = p_id for update;
  if note.person_id <> v_person then
    note := null; answer := 'no_aplicada'; reason := 'ese registro es de otra persona'; return;
  end if;
  if note.answer in ('aplicada', 'no_aplicada', 'por_revisar') then
    answer := note.answer; reason := note.reason; done := true; return;
  end if;
  if t.kind is null then answer := 'no_aplicada'; reason := 'esta app mandó algo que el sistema no conoce'; return; end if;
  -- El archivo se dañó en el teléfono: de él solo llegó su nombre, que dice qué era, de qué sitio y a qué hora.
  if p_data -> '_damaged' = 'true' then answer := 'no_aplicada'; reason := 'el archivo se dañó en el teléfono'; return; end if;
  if v_long then answer := 'no_aplicada'; reason := 'lo anotado es demasiado largo'; return; end if;
  -- 5. La hora: siempre la del primer envío.
  select * into h from private.note_hour(note.said_at, note.clock, null, note.arrived_at);
  if t.bucket is not null and note.photo_path is null then
    v_path := private.note_photo_path(p_id, p_kind, p_data, v_person, v_company);
    if v_path is null then answer := 'no_aplicada'; reason := 'esa foto es de otro registro'; return; end if;
  end if;
  update private.note_inbox n set sure = h.sure, at = h.at, late = h.late, photo_bucket = coalesce(n.photo_bucket, t.bucket), photo_path = coalesce(n.photo_path, v_path)
   where n.id = p_id returning n.* into note;
  -- 6. Si vale para esa hora. Lo de quien no volvió lo entrega otro a las 48 horas, y nunca se aplica solo.
  if p_key is not null then
    select k.answer into answer from private.note_key_owner(p_key, h.at, h.sure, note.clock) k;
    if answer = 'vale' then answer := null; end if;
  elsif v_person <> v_uid then
    answer := 'por_revisar';
  end if;
  reason := case answer when 'espera' then 'espera a que entre su dueño'
                        when 'por_revisar' then case when v_person <> v_uid then 'la entregó otra persona en ese teléfono' else 'no se pudo comprobar que sea de su turno en ese teléfono' end end;
end $$;

create or replace function public.note_send(p_id uuid, p_kind text, p_data jsonb, p_said timestamptz, p_clock jsonb default null, p_key text default null, p_owner uuid default null) returns jsonb
language plpgsql security definer set search_path = '' set statement_timeout = '8s' set lock_timeout = '1s'
as $$
declare
  o record;
  r record;
  d record;
  v_left private.note_inbox%rowtype;
  v_mine boolean;
begin
  select * into o from private.note_open(p_id, p_kind, p_data, p_said, p_clock, p_key, p_owner);
  if o.done or (o.note).id is null then
    -- Lo repetido contesta lo mismo, con su detalle. Con la llave, o si la entrega otra persona, solo si entró y por qué.
    v_mine := p_key is null and (o.note).person_id is not distinct from (select auth.uid());
    return jsonb_strip_nulls(jsonb_build_object('answer', o.answer, 'reason', o.reason, 'wait_s', o.wait_s, 'told', case when v_mine then (o.note).rang end))
      || case when v_mine and (o.note).result is not null then jsonb_build_object('result', (o.note).result) else '{}' end;
  end if;
  -- 7 y 8. Entra a nombre de su dueño, con la respuesta y los avisos de siempre.
  -- Antes, si le toca: lo que va detrás de otra lo dice private.note_after, y el puesto que quedó atrás se entrega primero.
  if o.answer is null or o.answer = 'por_revisar' then select * into d from private.note_after(o.note); else select null::text as answer, null::text as reason into d; end if;
  if d.answer is null and o.answer is null then v_left := private.note_left_from(o.note, p_data); end if;
  if d.answer is not null then
    select d.answer as answer, d.reason as reason, 'after'::text as code, null::jsonb as result, (o.note).first_failed_at as failed_at, (o.note).told_failing as told, false as rang into r;
  elsif v_left.id is not null then
    select * into r from private.note_left_post(o.note, p_data, v_left);
  else
    select * into r from private.note_run(o.note, (o.note).kind, p_data, o.answer, o.reason);
  end if;
  update private.note_inbox n
     set answer = r.answer, reason = left(r.reason, 500), code = r.code, tries = n.tries + 1, first_failed_at = r.failed_at, told_failing = r.told, rang = r.rang, result = case when r.answer = 'aplicada' then r.result end,
         -- Se escribe con el primer "no", antes de que alguien corrija la causa.
         unassigned = r.answer = 'por_revisar' and n.site_id is not null and coalesce(p_data ->> 'p_kind', '') in ('shift_start', 'reception')
                      and exists (select 1 from private.post_entry(n.person_id, n.site_id, n.at) e where e.code = 'none'),
         body = case when r.answer in ('no_aplicada', 'por_revisar') and pg_column_size(p_data) <= 32768 then p_data - 'p_ticket' end
   where n.id = p_id;
  -- Con la llave no se lee nada: solo si entró y por qué.
  return jsonb_strip_nulls(jsonb_build_object('answer', r.answer, 'reason', r.reason, 'told', case when p_key is null then r.rang or r.answer = 'otra_vez' and r.told end)) || case when p_key is null and r.result is not null then jsonb_build_object('result', r.result) else '{}' end;
end $$;

-- barrera: quita líneas de private.note_cleanup: el detalle de la respuesta se borra con lo anotado
create or replace function private.note_cleanup() returns void
language sql security definer set search_path = ''
as $$
  update private.note_inbox set body = null, result = null where (answer = 'no_aplicada' or answer = 'aplicada' and resolved_at is not null) and body is not null and arrived_at < now() - interval '90 days';
  update private.note_inbox set result = null where result is not null and arrived_at < now() - interval '90 days';
  delete from private.note_inbox where answer = 'aplicada' and resolved_at is null and sure and arrived_at < now() - interval '90 days'
    and (photo_path is null or photo_deleted_at is not null or private.note_photo_used(photo_path));
  delete from private.note_keys where least(closed_at, issued_at + interval '30 days') < now() - interval '30 days';
$$;

-- ───────────────────────── 4. La lista ─────────────────────────
create or replace function private.note_fix(p_note private.note_inbox, p_applies boolean, p_leaves boolean, out why text, out fix text, out load_shift boolean)
language plpgsql stable security definer set search_path = ''
as $$
declare
  e record;
  v_name text;
  v_off text;
  d record;
  a record;  -- cómo se llama lo que va antes: «su cambio a Portón de las 2:00 PM»
  v_ronda boolean := p_note.kind in ('patrol_scan', 'patrol_photo');
  v_post uuid := private.try_uuid(coalesce(p_note.body ->> 'p_post_id', p_note.body ->> 'p_to_post'));
begin
  -- No decide nada ni mira el texto del motivo: le pregunta la causa a quien ya la decide, y lo que otra función le dijo al guarda va entre comillas. p_applies y p_leaves: lo que private.note_can contestó de quien revisa.
  why := case when p_note.code is null then upper(left(p_note.reason, 1)) || substr(p_note.reason, 2) || '.' else 'El sistema le contestó: «' || p_note.reason || '».' end; load_shift := false;
  select coalesce(split_part(p.full_name, ' ', 1), 'esa persona') into v_name from (select 1) uno left join public.profiles p on p.id = p_note.person_id;
  v_off := coalesce((select 'Su cuenta está desactivada.' from public.profiles p where p.id = p_note.person_id and not p.active),
                    (select 'El sitio ' || s.name || ' está desactivado.' from public.sites s where s.id = p_note.site_id and not s.active));
  if p_note.site_id is not null and (p_note.body ->> 'p_kind' in ('shift_start', 'reception') or p_note.kind = 'rotate') then
    select x.ok, x.code, x.fact into e from private.post_entry(p_note.person_id, p_note.site_id, p_note.at) x
     where v_post is null or x.post_id = v_post or x.code = 'none' order by x.ok desc, x.from_at nulls last limit 1;
  else
    select true as ok, null as code, null as fact into e;
  end if;
  select x.* into d from private.note_after(p_note, true) x;
  select v.nombre, v.pron, v.nombre || coalesce(' ' || v.prep || ' ' || (select sp.name from public.site_posts sp where sp.id = v.post and sp.company_id = p_note.company_id), '') || ' de ' || private.when_text(p_note.company_id, (d.prev).at, now()) as completo,
         ' de ' || private.when_text(p_note.company_id, (d.prev).at, now()) as hora, coalesce((select sp.name from public.site_posts sp where sp.id = v.post and sp.company_id = p_note.company_id), 'otro puesto') as puesto into a
    from (select case when (d.prev).kind = 'rotate' then 'cambio' when (d.prev).kind = 'verification' then 'inicio' when (d.prev).kind in ('entry', 'gate_entry') then 'ingreso'
                      when (d.prev).body ->> 'p_kind' = 'reception' then 'recepción' when (d.prev).body ->> 'p_kind' = 'delivery' then 'entrega' else 'registro' end as nombre,
                 case when (d.prev).body ->> 'p_kind' in ('reception', 'delivery') then 'la' else 'lo' end as pron, case when (d.prev).kind = 'rotate' then 'a' else 'de' end as prep,
                 private.try_uuid(coalesce((d.prev).body ->> 'p_to_post', (d.prev).body ->> 'p_post_id')) as post) v;
  case
  when p_note.kind = 'cover_arrive' then
    fix := case when p_leaves then 'Esta llegada ya no se puede aplicar: necesitaba la comprobación de ese teléfono en el momento. Llame a ' || v_name || ' y déjela sin aplicar con lo que le diga.'
                else 'Esta llegada ya no se puede aplicar. La revisa la administración.' end;
  when not p_applies then
    fix := 'La administración lo dejó sin aplicar: solo ella puede aplicarlo.';
  when d.answer is not null then
    why := case when v_ronda then 'Es una ronda de ' || a.puesto || ', y su ' || a.nombre || ' ' || case when a.nombre = 'cambio' then 'a' else 'de' end || ' ese puesto no ha entrado.' end;
    fix := case when v_ronda then 'Primero resuelva ' || case a.pron when 'la' then 'la ' else 'el ' end || a.nombre || a.hora || ': aplíque' || a.pron || ' o, si no puede entrar, ' else 'Primero aplique su ' || a.nombre || a.hora || '. Si no puede entrar, ' end
           || case when p_leaves then 'déje' || a.pron || ' sin aplicar.' else 'la administración ' || a.pron || ' deja sin aplicar.' end;
  when p_note.code = 'FOTO1' then
    why := 'La foto no llegó al sistema y ya no está en el teléfono. No se puede aplicar.';
    fix := case when p_leaves then 'Déjela sin aplicar.' else 'La administración la deja sin aplicar.' end;
  when p_note.code = 'after' then
    why := 'Su ' || a.completo || case when (d.prev).answer = 'por_revisar' then ' se dejó sin aplicar.' else ' ya se resolvió.' end;
    fix := case when v_ronda and (d.prev).answer = 'por_revisar' then 'Al aplicar esta ronda, cuenta en el puesto que el sistema le tenía a esa hora, o queda anotada sin contar.'
                else 'Toque Aplicar: el sistema dice si puede entrar.' end;
  when p_note.kind = 'rotate' and p_note.code = '23514' then
    why := p_note.reason;
    fix := 'Lo que anotó después en ' || coalesce((select sp.name from public.site_posts sp where sp.id = v_post and sp.company_id = p_note.company_id), 'el otro puesto') || ' se puede aplicar cuando '
           || case when p_leaves then 'usted' else 'la administración' end || ' deje sin aplicar este cambio.';
  when p_note.code is null then
    fix := 'No se pudo comprobar que lo hizo en su turno. Llame a ' || v_name || ' y, si es suyo, aplíquelo.';
  when p_note.kind in ('fault_reply', 'consequence_answer') then
    fix := 'Ya puede leerla aquí. Si no hay nada que corregir, déjela sin aplicar con lo que decida.';
  when v_off is not null then
    why := v_off;
    fix := case when p_leaves then 'Actívelo para aplicar, o déjelo sin aplicar.' else 'Avise a la administración.' end;
  when e.code = 'none' then
    why := e.fact; load_shift := p_leaves or private.can_manage_shifts(p_note.site_id, p_note.company_id);
    fix := case when load_shift then 'Cárguele el turno de esa hora y toque Aplicar.' else 'Pídale a la administración que le cargue el turno de esa hora.' end;
  when e.ok is not true then
    why := coalesce(e.fact, why);
    fix := case when p_leaves then 'Si es un error, corrija los turnos. Si no, déjelo sin aplicar.' else 'Avise a la administración.' end;
  else
    fix := 'Corrija eso y toque Aplicar.';
  end case;
end $$;

create or replace function public.note_apply(p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' set statement_timeout = '8s' set lock_timeout = '1s'
as $$
declare
  v_uid uuid := (select auth.uid());
  n private.note_inbox%rowtype;
  c record;
  r record;
  d record;
  h private.note_inbox%rowtype;
  v_me text;
  v_who text;
  v_done text;
  v_alert uuid;
  a public.alerts%rowtype;
begin
  select * into n from private.note_inbox x where x.id = p_id for update;
  select x.* into c from private.note_can(n.company_id, n.site_id, n.kind, private.try_uuid(n.body ->> 'p_alert_id'), n.resolved_at is not null) x;
  if n.id is null or not c.sees then
    raise exception 'Esto lo aplica el supervisor del sitio o la administración.' using errcode = '42501';
  end if;
  if n.answer is distinct from 'por_revisar' then
    return jsonb_build_object('answer', 'ya', 'message', coalesce((select p.full_name from public.profiles p where p.id = n.resolved_by) || ' ya lo aplicó a las ' || private.hora(n.company_id, n.resolved_at) || '.',
      'Este registro ya no está por revisar.'));
  end if;
  if not c.applies then return jsonb_build_object('answer', 'por_revisar', 'message', (select f.fix from private.note_fix(n, c.applies, c.leaves) f)); end if;
  -- Lo que va detrás de otra que sigue por revisar: primero la otra. Qué decirle lo dice private.note_fix.
  select * into d from private.note_after(n, true);
  if d.answer is not null then return jsonb_build_object('answer', 'por_revisar', 'message', (select concat_ws(' ', f.why, f.fix) from private.note_fix(n, c.applies, c.leaves) f)); end if;
  -- Si no hay lugar no se hace fila: el renglón queda como estaba y la pantalla lo repite.
  if not private.note_turn(n.company_id) then return jsonb_build_object('answer', 'otra_vez', 'wait_s', 5); end if;
  select * into r from private.note_run(n, n.kind, n.body, p_send => false);
  if r.answer = 'otra_vez' then return jsonb_build_object('answer', 'otra_vez', 'wait_s', 5); end if;
  if r.answer <> 'aplicada' then
    update private.note_inbox x set reason = left(r.reason, 500), code = r.code, tries = x.tries + 1 where x.id = p_id returning x.* into n;
    return jsonb_build_object('answer', 'por_revisar', 'message', (select concat_ws(' ', f.why, f.fix) from private.note_fix(n, c.applies, c.leaves) f));
  end if;

  select p.full_name into v_me from public.profiles p where p.id = v_uid;
  select p.full_name into v_who from public.profiles p where p.id = n.person_id;
  v_done := 'lo aplicó ' || coalesce(v_me, 'la administración') || ' a las ' || private.hora(n.company_id, now()) || '.';
  -- Su aviso "No se guardó" ya no hace falta. Si alguien lo tiene en la mano no se le espera: falla la llamada entera y la pantalla la repite.
  select x.id into v_alert from public.alerts x
   where x.source = 'other' and x.source_id in (n.id, private.op_retry_key(n.id)) and private.relief_case_open(x) for no key update nowait;
  if v_alert is not null then perform private.op_alert_done(v_alert, 'Ya está guardado: ' || v_done || ' No se perdió.', v_uid); end if;
  -- Si por no haber iniciado ya se había cerrado un caso, no se reabre ni cambia la falta: ahí queda escrito que sí inició.
  if n.kind = 'verification' then
    select x.* into a from public.shift_verifications v join public.alerts x on x.source = 'late_start' and x.source_id in (private.late_key(v.shift_id, 'late'), private.late_key(v.shift_id, '30'))
     where v.client_id = private.try_uuid(n.body ->> 'p_client_id') and x.case_state = 'closed' and x.closed_at < now() order by x.created_at desc limit 1;
    if a.id is not null then
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', left(coalesce(v_who, 'El guarda')
        || case when n.sure then ' sí inició a las ' || private.hora(n.company_id, n.at) else ' sí inició; su teléfono marcaba las ' || private.hora(n.company_id, n.said_at) || ', sin comprobar' end
        || '. El registro entró tarde y ' || v_done, 600));
    end if;
  end if;
  update private.note_inbox x
     set answer = 'aplicada', reason = null, code = null, tries = x.tries + 1, resolved_by = v_uid, resolved_role = private.acting_role(n.site_id), resolved_at = now(), case_id = a.id,
         -- Si antes la dejaron sin aplicar, quién y por qué se sigue viendo.
         resolved_why = case when n.resolved_at is not null then coalesce((select p.full_name from public.profiles p where p.id = n.resolved_by), 'La administración') || ' lo había dejado sin aplicar a '
                               || private.when_text(n.company_id, n.resolved_at, now()) || '. Motivo: ' || n.resolved_why end,
         -- El documento de la visita ya está en su registro: no queda una segunda copia.
         body = x.body #- '{p_data,doc_number}'
   where x.id = p_id;
  -- Con ella entra lo que le cuelga: sus fotos y su ubicación. La que no entre se queda por revisar y, ya sin nada delante, sale sola en la lista.
  for h in select x.* from private.note_inbox x where x.after_id = n.id and x.person_id = n.person_id and x.answer = 'por_revisar'
            and x.kind in (select k.kind from private.note_kinds() k where k.behind = 'cuelga') order by x.said_at, x.id for update loop
    select * into r from private.note_run(h, h.kind, h.body, p_send => false, p_hangs => true);
    update private.note_inbox x set answer = case when r.answer = 'aplicada' then 'aplicada' else 'por_revisar' end, reason = case when r.answer <> 'aplicada' then left(r.reason, 500) end, code = case when r.answer <> 'aplicada' then r.code end,
           tries = x.tries + 1, resolved_by = case when r.answer = 'aplicada' then v_uid end, resolved_role = case when r.answer = 'aplicada' then private.acting_role(n.site_id) end, resolved_at = case when r.answer = 'aplicada' then now() end
     where x.id = h.id;
  end loop;
  insert into public.audit_log (company_id, actor, action, target_user, detail) values (n.company_id, v_uid, 'note_applied', n.person_id, n.kind || ' · ' || p_id);
  return jsonb_build_object('answer', 'aplicada');
end $$;

create or replace function public.notes_review_count(p_company uuid default null) returns int
language sql stable security definer set search_path = ''
as $$
  select coalesce(sum(g.n), 0)::int
    from (select x.company_id, x.site_id, x.kind, private.try_uuid(x.body ->> 'p_alert_id') as alert, count(*) as n from private.note_inbox x join private.note_kinds() k on k.kind = x.kind
           where (k.behind is distinct from 'cuelga' or x.after_id is null or (private.note_after(x, true)).answer is null) and x.answer = 'por_revisar' and x.resolved_at is null
             and x.company_id = any (array(select c.id from public.companies c where c.id = coalesce(p_company, c.id) and (c.id = (select private.user_company()) or private.is_admin_of(c.id))))
           group by 1, 2, 3, 4) g
   cross join lateral private.note_can(g.company_id, g.site_id, g.kind, g.alert, false) c where c.sees
$$;

create or replace function public.notes_to_review(p_site uuid default null, p_shift uuid default null, p_done boolean default false, p_company uuid default null)
returns table (id uuid, company_id uuid, person_id uuid, person text, site_id uuid, site text, kind text, data jsonb, said_at timestamptz, at timestamptz, sure boolean, arrived_at timestamptz, has_photo boolean,
  delivered_by text, why text, fix text, can_load_shift boolean, can_apply boolean, can_leave boolean, unassigned boolean, resolved_by text, resolved_same boolean, resolved_at timestamptz, resolved_why text, applied boolean, case_id uuid)
language sql stable security definer set search_path = ''
as $$
  -- Con un turno: lo de esa persona a esa hora, resuelto o no. Sin él: lo que falta revisar, o con p_done lo último resuelto.
  -- Lo que cuelga de otro registro entra con él: solo sale si el suyo ya entró y ella no.
  -- De lo anotado sale solo lo que hace falta para reconocerlo: nunca el número de documento ni una llave.
  with falta as materialized (
    select x as n, private.try_uuid(x.body ->> 'p_alert_id') as alert, x.answer = 'por_revisar' and x.resolved_at is not null as dejada from private.note_inbox x join private.note_kinds() k on k.kind = x.kind left join public.shifts sh on sh.id = p_shift
     where (k.behind is distinct from 'cuelga' or x.after_id is null or x.answer = 'por_revisar' and (private.note_after(x, true)).answer is null)
       and x.company_id = any (array(select c.id from public.companies c where c.id = coalesce(p_company, c.id) and (c.id = (select private.user_company()) or private.is_admin_of(c.id))))
       and (p_site is null or x.site_id = p_site)
       and case when p_shift is not null then x.person_id = sh.guard_id and x.site_id = sh.site_id and x.at >= private.arrival_from(sh.starts_at) and x.at < sh.ends_at and (x.answer = 'por_revisar' or x.resolved_at is not null)
                when p_done then x.resolved_at is not null
                else x.answer = 'por_revisar' and x.resolved_at is null end),
  -- Quién puede se pregunta una vez por sitio y clase, y qué corregir solo de lo que se va a mostrar.
  puede as materialized (
    select d.*, c.* from (select distinct (f.n).company_id, (f.n).site_id, (f.n).kind, f.alert, f.dejada from falta f) d
     cross join lateral private.note_can(d.company_id, d.site_id, d.kind, d.alert, d.dejada) c where c.sees),
  -- En el orden en que se hicieron, y cada foto después de su registro. Lo resuelto, lo último primero.
  salen as materialized (
    select f.n, c.applies, c.leaves, s.name as site, coalesce(p.full_name, (select d.label from public.devices d where d.auth_user_id = x.person_id limit 1), 'Garita') as person,
           row_number() over (order by case when p_done then x.resolved_at end desc,
             coalesce(p.full_name, (select d.label from public.devices d where d.auth_user_id = x.person_id limit 1), 'Garita'), s.name, x.person_id, x.photo_path is not null, x.said_at) as pos
      from falta f
     cross join lateral (select (f.n).*) x
      join puede c on c.company_id = x.company_id and c.site_id is not distinct from x.site_id and c.kind = x.kind and c.alert is not distinct from f.alert and c.dejada = f.dejada
      left join public.profiles p on p.id = x.person_id
      left join public.sites s on s.id = x.site_id
     order by pos limit 500)
  select n.id, n.company_id, n.person_id, o.person, n.site_id, o.site, n.kind,
         jsonb_strip_nulls(jsonb_build_object('kind', n.body ->> 'p_kind', 'category', n.body ->> 'p_category', 'text', left(coalesce(n.body ->> 'p_body', n.body ->> 'p_comment'), 300),
           'name', left(n.body -> 'p_data' ->> 'person_name', 120), 'plate', left(n.body -> 'p_data' ->> 'plate', 20),
           'post', (select sp.name from public.site_posts sp where sp.id = private.try_uuid(coalesce(n.body ->> 'p_post_id', n.body ->> 'p_to_post')) and sp.company_id = n.company_id))),
         n.said_at, n.at, n.sure, n.arrived_at, n.photo_path is not null, (select x.full_name from public.profiles x where x.id = n.delivered_by),
         f.why, f.fix, coalesce(f.load_shift, false), n.answer = 'por_revisar' and o.applies, n.answer = 'por_revisar' and n.resolved_at is null and o.leaves,
         n.unassigned and o.leaves, (select x.full_name from public.profiles x where x.id = n.resolved_by), n.resolved_by = n.person_id, n.resolved_at, n.resolved_why,
         n.answer = 'aplicada', case when o.leaves then n.case_id end
    from salen o
   cross join lateral (select (o.n).*) n
    left join lateral private.note_fix(o.n, o.applies, o.leaves) f on n.answer = 'por_revisar'
   order by o.pos
$$;

-- ───────────────────────── 5. El cambio de puesto ─────────────────────────
create or replace function public.rotate_post(p_client_id uuid, p_from_post uuid, p_from_items jsonb, p_to_post uuid, p_to_items jsonb, p_orders_seen boolean DEFAULT false, p_shift_id uuid DEFAULT NULL::uuid, p_lat double precision DEFAULT NULL::double precision, p_lng double precision DEFAULT NULL::double precision, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_clock jsonb DEFAULT NULL::jsonb)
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
  v_until timestamptz;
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

  -- Un cambio que se quedó atrás (R7): a esa hora tenía el puesto de donde salía, y después lo entregó o recibió otro. Ya no entra: lo devolvería a un
  -- puesto que dejó. Si se lo recibió otra persona, o lo entregó la base por este mismo cambio (private.note_left_post), sí entra.
  select s.ended_at into v_until from public.post_stays s cross join private.note_read(p_happened_at, p_clock) n
   where s.post_id = p_from_post and s.guard_id = v_uid and s.reception_id is not null and s.since <= n.decides_at and s.ended_at > n.decides_at and s.reason in ('delivered', 'moved', 'renewed')
     and not exists (select 1 from public.post_handovers h where h.id = s.ended_ref and h.client_id = p_client_id)
   order by s.ended_at desc limit 1;
  if v_until is not null then
    raise exception '%', (select sp.name || ' estuvo a nombre de ' || split_part(p.full_name, ' ', 1) || ' hasta ' || private.when_text(sp.company_id, v_until, now()) || '. Ese cambio no puede entrar.'
      from public.site_posts sp join public.profiles p on p.id = v_uid where sp.id = p_from_post) using errcode = '23514';
  end if;
  v_delivered := exists (select 1 from public.post_handovers h where h.client_id = p_client_id and h.actor_id = v_uid);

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

-- ───────────────────────── La hora de un envío que tarda (docs/disenos/la-hora-de-un-envio-demorado.md) ─────────────────────────
-- barrera: quita líneas de private.note_hour: compara el reloj del teléfono con la hora del servidor al enviar y ya no con la llegada
create or replace function private.note_hour(p_said timestamptz, p_clock jsonb default null, p_floor timestamptz default null, p_now timestamptz default now(),
  out at timestamptz, out decides_at timestamptz, out sure boolean, out said timestamptz, out late boolean)
language sql stable set search_path = ''
as $$
  -- Solo calcula. p_clock es lo que el teléfono sabe de su reloj: age_s, cuántos segundos contó desde el toque; sent, qué hora marcaba al
  -- enviar; server, qué hora era entonces en el servidor; good_at, su último contacto con el servidor. p_floor: antes de esa hora no pudo ser.
  -- El reloj del teléfono se compara con server y no con la llegada: un envío que tarda no es un reloj malo. Las apps que no lo mandan, con la llegada.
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
                         case when a.age >= 0 and abs(extract(epoch from a.sent_at - p_said) - a.age) >= 60 then a.sent_at - make_interval(secs => a.age)
                              when a.age < 0 and abs(extract(epoch from a.sent_at - (p_clock ->> 'sent')::timestamptz)) >= 60
                                then p_said + (a.sent_at - (p_clock ->> 'sent')::timestamptz)
                              else p_said end as t
                    from (select coalesce((p_clock ->> 'age_s')::double precision, -1) as age, least(coalesce((p_clock ->> 'server')::timestamptz, p_now), p_now) as sent_at) a) c) f
$$;

revoke all on function private.note_kinds(), private.note_after(private.note_inbox, boolean), private.note_do(text, jsonb, timestamptz, jsonb, uuid, text, text, boolean), private.note_run(private.note_inbox, text, jsonb, text, text, boolean, uuid, boolean),
  private.note_left_from(private.note_inbox, jsonb), private.note_left_post(private.note_inbox, jsonb, private.note_inbox) from public, anon, authenticated;
set local check_function_bodies = on;
