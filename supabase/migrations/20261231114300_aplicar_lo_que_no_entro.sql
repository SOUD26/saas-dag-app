-- El botón "Aplicar": lo que el teléfono anotó y la base no aceptó queda en una lista, y entra cuando alguien corrige la causa y lo toca.
-- Diseño: docs/disenos/aplicar-lo-que-no-entro.md. Pruebas: supabase/tests/aplicar_lo_que_no_entro.sql, aplicar_quien_puede.sql, puerta_respuestas.sql,
-- dos_conexiones/aplicar_a_la_vez.sh y una_regla_un_dueno.sql (R29).
--
-- Causa: un "no" solo se le contestaba al teléfono, repartido por el código del error y no por lo que significa para la persona. No quedaba en ninguna
-- lista de quien puede corregirlo: si ese teléfono se pierde, se pierde lo anotado.
-- Corrección: qué se hace con un "no", y si suena, lo dice solo private.note_verdict. Las dos listas de códigos de la app se borran cuando el teléfono
-- pase a la puerta. Hoy ningún teléfono la usa: esta migración no le cambia nada al guarda.
--
-- barrera: quita líneas de private.note_verdict: la lista de códigos que "esperan" en el teléfono y la que se descarta; los dos quedan por revisar.
-- barrera: quita líneas de public.note_send: cómo se entra a nombre del dueño pasa a private.note_run, y si un "no" suena, a private.note_verdict.
-- barrera: quita líneas de public.report_op_saved: cerrar el aviso pasa a private.op_alert_done.
set local check_function_bodies = off;

-- ───────────────────────── 1. Lo que hay que saber de cada anotación ─────────────────────────
alter table private.note_inbox
  add column site_id uuid,
  add column phone_key uuid,
  add column at timestamptz,
  add column late boolean not null default false,
  add column code text,
  add column unassigned boolean not null default false,
  add column resolved_by uuid,
  add column resolved_role text,
  add column resolved_at timestamptz,
  add column resolved_why text,
  add column case_id uuid;
create index note_inbox_review_idx on private.note_inbox (company_id, site_id) where answer = 'por_revisar' and resolved_at is null;
comment on column private.note_inbox.site_id is 'De qué sitio es, según private.note_site. Vacío: no lo dice, o dijo uno de otra empresa.';
comment on column private.note_inbox.phone_key is 'Con qué teléfono se hizo.';
comment on column private.note_inbox.at is 'A qué hora fue y si llegó tarde (late), según private.note_hour en el primer envío.';
comment on column private.note_inbox.code is 'Con qué código la rechazó la base la última vez. Vacío: no se intentó, porque no se pudo comprobar de quién era.';
comment on column private.note_inbox.unassigned is 'Inicio sin asignación: esa persona no tenía ningún turno a esa hora. Se escribe en el primer "no"; después ya no se sabría.';
comment on column private.note_inbox.resolved_by is 'Quién la aplicó, o la dejó sin aplicar (entonces resolved_why dice por qué, y answer sigue en por_revisar).';
comment on column private.note_inbox.resolved_why is 'Por qué se dejó sin aplicar. Si después se aplicó, quién la había dejado, cuándo y por qué.';
comment on column private.note_inbox.case_id is 'El caso ya cerrado donde quedó escrito que entró tarde.';

-- ───────────────────────── 2. Las dueñas ─────────────────────────
create function private.note_site(p_data jsonb, p_person uuid, p_company uuid) returns uuid
language sql stable security definer set search_path = ''
as $$
  select s.id from public.sites s
   where s.company_id = p_company and s.id = coalesce(
     private.try_uuid(coalesce(p_data ->> 'p_site_id', p_data ->> '_site')),
     private.try_uuid(split_part(p_data ->> 'path', '/', 2)),
     (select x.site_id from public.site_posts x where x.id = private.try_uuid(coalesce(p_data ->> 'p_post_id', p_data ->> 'p_to_post'))),
     (select x.site_id from public.shifts x where x.id = private.try_uuid(p_data ->> 'p_shift')),
     (select x.site_id from public.alerts x where x.id = private.try_uuid(coalesce(p_data ->> 'p_alert_id', p_data ->> 'p_alert'))),
     (select x.site_id from public.photo_tasks x where x.id = private.try_uuid(p_data ->> 'p_task')),
     (select x.site_id from public.patrol_points x where x.id = private.try_uuid(p_data ->> 'p_point') or x.code = p_data ->> 'p_code'),
     (select x.site_id from public.devices x where x.auth_user_id = p_person and x.kind = 'gate'),
     (select x.site_id from public.access_entries x where x.id = private.try_uuid(coalesce(p_data ->> 'entry_id', p_data ->> 'p_id'))),
     (select x.site_id from public.site_log x where x.id = private.try_uuid(p_data ->> 'p_log_id')))
$$;
comment on function private.note_site is 'Única que dice de qué sitio es una anotación. Vacío: no lo dice, o es de otra empresa.';

create function private.note_can(p_company uuid, p_site uuid, p_kind text, p_alert uuid, p_left boolean, out sees boolean, out applies boolean, out leaves boolean)
language sql stable security definer set search_path = ''
as $$
  -- La versión del guarda sobre una falta la lee solo quien dice su dueña (regla base 36). Si esa falta no existe en su empresa, la administración.
  -- "Llegué" necesita la llave del pánico de ese teléfono y la puerta no la guarda nunca: no se puede aplicar.
  -- Lo que la administración dejó sin aplicar (p_left), solo ella lo aplica después.
  select v.ve, v.ve and p_kind is distinct from 'cover_arrive' and (x.adm or not p_left), v.ve and x.adm
    from (select private.is_admin_of(p_company) as adm, p_site is not null and private.photo_manages_site(p_site) as suyo) x
   cross join lateral (select case when p_kind in ('fault_reply', 'consequence_answer') and exists (select 1 from public.alerts a where a.id = p_alert and a.company_id = p_company)
                                   then private.is_fault_reply_recipient(p_alert)
                                   when p_kind in ('fault_reply', 'consequence_answer') then x.adm
                                   else x.adm or x.suyo end as ve) v
$$;
comment on function private.note_can is 'Única que dice si quien pregunta ve, aplica o deja sin aplicar una anotación por revisar. De quién es el sitio lo contesta private.photo_manages_site.';

drop function private.note_verdict(text, text, jsonb);
create function private.note_verdict(p_group text, p_code text, p_result jsonb default null, p_now boolean default false, p_door text default null,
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
      when p_group = 'cubrir' then case when p_code in ('42501', 'P0001', '22023', '22P02', '23503') then 'no_aplicada' else 'otra_vez' end
      when p_code not in ('42501', 'P0001', '22023', '22P02', '23503', '23505', '23514') then 'otra_vez'
      when p_now then 'no_aplicada'
      else 'por_revisar' end as a) v
$$;
comment on function private.note_verdict is 'Única que dice qué se hace con un "no" de la base (queda por revisar, es para siempre, espera o se intenta otra vez) y si le suena al supervisor.';

drop function private.note_kinds();
create function private.note_kinds() returns table(kind text, grp text, roles text[], tells boolean, bucket text, moves text[])
language sql immutable set search_path = ''
as $$
  -- grp: con qué lista de respuestas se lee. tells: si un "no" le avisa al supervisor, como hoy. bucket: si lleva foto, en qué carpeta.
  -- moves: con qué p_kind pide entrar o moverse de un puesto; vacío entre comillas, siempre.
  select v.kind, v.grp, v.roles, v.tells, v.bucket, v.moves from (values
    ('verification',       'guarda', '{guard}'::text[], true,  null::text, '{shift_start}'::text[]),
    ('handover',           'guarda', '{guard}', true,  null, '{reception,delivery}'),
    ('rotate',             'guarda', '{guard}', true,  null, '{""}'),
    ('entry',              'guarda', '{guard}', true,  null, null),
    ('exit',               'guarda', '{guard}', true,  null, null),
    ('log',                'guarda', '{guard}', true,  null, null),
    ('incident',           'guarda', '{guard}', true,  null, null),
    ('evidence',           'guarda', '{guard}', false, null, null),
    ('patrol_scan',        'guarda', '{guard}', true,  null, null),
    ('report_cannot',      'guarda', '{guard}', true,  null, null),
    ('alert_reply',        'guarda', '{guard}', true,  null, null),
    ('fault_reply',        'guarda', '{guard}', true,  null, null),
    ('return_answer',      'guarda', '{guard}', true,  null, null),
    ('consequence_answer', 'guarda', '{guard}', true,  null, null),
    ('clock_jump',         'guarda', '{guard}', true,  null, null),
    ('photo',              'guarda', '{guard}', true,  'visitor_docs', null),
    ('log_photo',          'guarda', '{guard}', true,  'incident_photos', null),
    ('verif_photo',        'guarda', '{guard}', true,  'incident_photos', null),
    ('report',             'guarda', '{guard}', true,  'photo_reports', null),
    ('patrol_photo',       'guarda', '{guard}', true,  'patrol_photos', null),
    ('gate_entry',         'guarda', '{gate}',  false, null, null),
    ('gate_exit',          'guarda', '{gate}',  false, null, null),
    ('gate_photo',         'guarda', '{gate}',  false, 'visitor_docs', null),
    ('cover_arrive',       'cubrir', '{guard,supervisor,company_admin}', false, null, null),
    ('cover_cant',         'cubrir', '{guard,supervisor,company_admin}', false, null, null),
    ('cover_delay',        'cubrir', '{guard,supervisor,company_admin}', false, null, null),
    ('cover_photo',        'cubrir', '{guard,supervisor,company_admin}', false, 'incident_photos', null)
  ) v(kind, grp, roles, tells, bucket, moves)
$$;
comment on function private.note_kinds is 'Única lista de lo que se puede guardar para después, con quién puede mandar cada cosa.';

create function private.op_alert_done(p_alert uuid, p_note text, p_by uuid default null) returns boolean
language plpgsql security definer set search_path = ''
as $$
begin
  update public.alerts a set reviewed_at = now(), reviewed_by = p_by, review_outcome = 'justified', review_note = p_note
   where a.id = p_alert and private.relief_case_open(a);
  return found;
end $$;
comment on function private.op_alert_done is 'Única que quita el aviso de una anotación que al final entró. Sin nombre: entró sola.';

create function private.note_run(p_note private.note_inbox, p_data jsonb, p_door text default null, p_why text default null, p_send boolean default true,
  out answer text, out reason text, out code text, out result jsonb, out failed_at timestamptz, out told boolean)
language plpgsql security definer set search_path = ''
as $$
declare
  v_claims text := current_setting('request.jwt.claims', true);
  v_as_owner boolean := (select auth.uid()) is distinct from p_note.person_id;
  t record;
  v record;
begin
  select k.* into t from private.note_kinds() k where k.kind = p_note.kind;
  reason := p_why; failed_at := p_note.first_failed_at; told := p_note.told_failing;
  -- Entra como esa persona, solo mientras dura: así valen las reglas y los disparadores de siempre.
  if v_as_owner then
    perform set_config('request.jwt.claims', json_build_object('sub', p_note.person_id, 'role', 'authenticated')::text, true);
  end if;
  if p_door is null then
    perform set_config('saas.note', p_note.id::text, true);
    begin
      result := private.note_do(p_note.kind, p_data, p_note.said_at, p_note.clock, p_note.phone_key, p_note.photo_bucket, p_note.photo_path);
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
    elsif v.rings or answer = 'otra_vez' and not told and now() >= failed_at + interval '10 minutes' then
      begin
        perform public.report_rejected_op(p_note.id, p_note.site_id, p_note.kind, p_data ->> '_label',
          case when answer = 'otra_vez' then 'el servidor no lo ha podido guardar; el teléfono lo sigue intentando' else reason end, p_note.said_at, answer = 'otra_vez');
      exception when insufficient_privilege or invalid_parameter_value then
        null;  -- ya no está en ese sitio: no hay a quién avisarle, como hoy
      end;
      told := told or answer = 'otra_vez';
    end if;
  end if;
  if v_as_owner then perform set_config('request.jwt.claims', coalesce(v_claims, '{}'), true); end if;
end $$;
comment on function private.note_run is 'Única que guarda una anotación a nombre de su dueño, con su hora y por las mismas reglas. La usan la puerta (public.note_send) y "Aplicar" (public.note_apply).';

-- La puerta de los puestos dice lo mismo de siempre, y ahora entrega aparte el hecho: así a quien revisa no se le repite el consejo que es para el guarda.
drop function private.post_entry(uuid, uuid, timestamptz);
create function private.post_entry(p_guard uuid, p_site uuid, p_at timestamp with time zone DEFAULT now())
 RETURNS TABLE(post_id uuid, shift_id uuid, cover_event uuid, from_at timestamp with time zone, until_at timestamp with time zone, ok boolean, code text, say text, fact text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  k record; h record; v_co uuid; v_margin interval; v_busy timestamptz; v_t0 timestamptz; v_n int := 0; v_site text; v_post text; v_who text;
  c_call constant text := ' Por favor llame a su supervisor.';
begin
  select s.company_id, s.name, make_interval(mins => s.relief_early_min) into v_co, v_site, v_margin from public.sites s where s.id = p_site;
  -- El que ya tiene sigue siendo suyo. Si a esa hora tiene un turno ahí (el segundo de un turno doble), lo que toque es de ese turno.
  for k in select s.post_id as p, t.shift_id as t from public.post_stays s
             left join lateral (select g.shift_id from private.guard_slots(p_guard, p_at) g
                                 where g.post_id = s.post_id and not g.over and g.ends_at > p_at and private.arrival_from(g.starts_at) <= p_at
                                 order by (g.cover_event is null) desc, g.starts_at limit 1) t on true
            where s.guard_id = p_guard and s.site_id = p_site and s.ended_at is null and s.reception_id is not null loop
    return query select k.p, k.t, null::uuid, p_at, 'infinity'::timestamptz, true, 'yours', null::text, null::text; v_n := v_n + 1;
  end loop;
  for k in
    select distinct on (g.post_id) g.*, sp.name from private.guard_slots(p_guard, p_at) g join public.site_posts sp on sp.id = g.post_id and sp.active
     where g.site_id = p_site and g.ends_at > p_at
       and not exists (select 1 from public.post_stays s where s.guard_id = p_guard and s.post_id = g.post_id and s.ended_at is null and s.reception_id is not null)
     order by g.post_id, g.over, (g.cover_event is null), g.starts_at
  loop
    v_n := v_n + 1; v_post := k.name; post_id := k.post_id; shift_id := k.shift_id; cover_event := k.cover_event;
    until_at := k.ends_at; v_t0 := greatest(k.starts_at, p_at);
    select * into h from private.post_held_at(k.post_id, p_at) x where x.guard_id <> p_guard;
    select p.full_name into v_who from public.profiles p where p.id = h.guard_id;
    if h.guard_id is null then                                   -- vacío: 2 horas antes, o antes si el supervisor dijo que sí
      from_at := case when k.cover_event is not null then k.starts_at else
        least(private.arrival_from(k.starts_at), (select min(e.happened_at) from public.shift_events e
                                                   where e.shift_id = k.shift_id and e.event = 'early_ok' and e.guard_id = p_guard)) end;
      code := 'early'; fact := 'Su turno en ' || v_post || ' empieza a ' || private.when_text(v_co, k.starts_at, p_at) || '. Puede recibir desde ' || private.when_text(v_co, from_at, p_at) || '.'; say := fact || ' Si lo necesitan antes, llame a su supervisor.';
    elsif k.over then                                            -- "Ya no vaya", y otro ya lo tiene
      from_at := null; code := 'not_needed'; fact := v_who || ' ya tiene ' || v_post || '.'; say := 'Ya no vaya: ' || fact || ' Llame a su supervisor para nuevas instrucciones.';
    else
      -- Ocupado: sale quien no tiene horario cuando empieza el de quien llega, o quien cubría y no firmó el acta.
      select max(g.ends_at) into v_busy from private.guard_slots(h.guard_id, p_at) g
       where h.signed and g.post_id = k.post_id and g.starts_at <= v_t0 and g.ends_at > v_t0;
      from_at := coalesce(v_busy, case when k.cover_event is null then k.starts_at - v_margin else k.starts_at end);
      if v_busy >= k.ends_at then from_at := null; end if;
      code := case when v_busy is null then 'early_relief' else 'busy' end;
      fact := v_who || ' tiene ' || v_post || case when from_at is null then ' hasta ' || private.when_text(v_co, v_busy, p_at) else '' end || '.';
      say := fact || case when from_at is null then c_call
               else ' Usted puede recibir desde ' || private.when_text(v_co, from_at, p_at) || '.' || case when v_busy is not null then ' Si hace falta antes, llame a su supervisor.' else '' end end;
    end if;
    ok := coalesce(p_at >= from_at and p_at < until_at, false);
    if ok then code := 'ok'; say := null; fact := null; end if;
    return next;
  end loop;
  if v_n > 0 then return; end if;
  -- Nada que recibir aquí: se dice el turno que terminó hoy, o que no tiene.
  post_id := null; shift_id := null; cover_event := null; from_at := null; until_at := null; ok := false; code := 'none';
  select sp.name, g.ends_at into k from private.guard_slots(p_guard, p_at) g join public.site_posts sp on sp.id = g.post_id
   where g.site_id = p_site and g.ends_at <= p_at order by g.ends_at desc limit 1;
  fact := case when k.name is not null then 'Su turno en ' || k.name || ' terminó a ' || private.when_text(v_co, k.ends_at, p_at) || '.' else 'No tiene turnos asignados en ' || v_site || '.' end; say := fact || c_call;
  return next;
end $function$;
revoke all on function private.post_entry(uuid, uuid, timestamptz) from public, anon, authenticated;

create function private.note_fix(p_note private.note_inbox, p_applies boolean, p_leaves boolean, out why text, out fix text, out load_shift boolean)
language plpgsql stable security definer set search_path = ''
as $$
declare
  e record;
  v_name text;
  v_off text;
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
  case
  when p_note.kind = 'cover_arrive' then
    fix := case when p_leaves then 'Esta llegada ya no se puede aplicar: necesitaba la comprobación de ese teléfono en el momento. Llame a ' || v_name || ' y déjela sin aplicar con lo que le diga.'
                else 'Esta llegada ya no se puede aplicar. La revisa la administración.' end;
  when not p_applies then
    fix := 'La administración lo dejó sin aplicar: solo ella puede aplicarlo.';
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
comment on function private.note_fix is 'Única que le dice a quien revisa qué le toca corregir. La causa se la pregunta a su dueña: private.post_entry, private.can_manage_shifts, o al motivo que dio la base.';

-- ───────────────────────── 3. La puerta ─────────────────────────
-- La constancia de una hora sin comprobar lleva cuándo llegó la anotación, no cuándo se guardó: private.note_judged decide con ella. Mientras las dos
-- eran casi lo mismo no se notaba; aplicada horas después, un relevo hecho en su turno se juzgaba con la hora de quien toca el botón.
drop function private.note_read(timestamptz, jsonb, timestamptz, timestamptz);
create function private.note_read(p_said timestamptz, p_clock jsonb default null, p_floor timestamptz default null, p_now timestamptz default now(),
  out at timestamptz, out decides_at timestamptz, out sure boolean, out said timestamptz, out late boolean, out told timestamptz, out clock jsonb, out arrived timestamptz)
language sql stable security definer set search_path = ''
as $$
  -- Con una anotación en curso vale lo que trajo la puerta; sin ella, lo que recibió la función. En el primer intento "ahora" es el de cada
  -- función; desde el segundo, cuando entró el primero.
  -- told, clock y arrived: la hora y el reloj que se usaron, tal como los dijo el teléfono, y cuándo llegó, para la constancia.
  select h.at, h.decides_at, h.sure, h.said, h.late, case when n.id is null then p_said else n.said_at end, case when n.id is null then p_clock else n.clock end,
         coalesce(n.arrived_at, now())
    from (select 1) uno
    left join private.note_current() n on true
    cross join lateral private.note_hour(case when n.id is null then p_said else n.said_at end, case when n.id is null then p_clock else n.clock end,
      p_floor, case when n.id is null or n.arrived_at = now() then p_now else n.arrived_at end) h
$$;
comment on function private.note_read is 'Le lleva a private.note_hour la hora y el reloj de lo que se está guardando: los de la puerta si vino por ahí, o los que recibió la función.';
revoke all on function private.note_read(timestamptz, jsonb, timestamptz, timestamptz) from public, anon, authenticated;

create or replace function private.note_take(p_kind text, p_ref uuid, p_site uuid, p_said timestamp with time zone, p_clock jsonb DEFAULT NULL::jsonb, p_floor timestamp with time zone DEFAULT NULL::timestamp with time zone, p_now timestamp with time zone DEFAULT now(), OUT at timestamp with time zone, OUT decides_at timestamp with time zone, OUT sure boolean, OUT said timestamp with time zone, OUT late boolean)
 RETURNS record
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_site uuid;
  v_company uuid;
  v_told timestamptz;
  v_clock jsonb;
  v_arrived timestamptz;
begin
  select h.at, h.decides_at, h.sure, h.said, h.late, h.told, h.clock, h.arrived into at, decides_at, sure, said, late, v_told, v_clock, v_arrived from private.note_read(p_said, p_clock, p_floor, p_now) h;
  if sure then return; end if;
  select s.id, s.company_id into v_site, v_company from public.sites s where s.id = p_site;
  -- El mismo envío otra vez no hace otro renglón.
  insert into private.note_receipts (id, person_id, company_id, site_id, kind, ref_id, said_at, clock, arrived_at)
  values (md5(concat_ws('|', 'note', v_uid, p_kind, p_ref, extract(epoch from v_told)))::uuid, v_uid, coalesce(v_company, private.user_company()),
          v_site, p_kind, p_ref, v_told, v_clock, v_arrived)
  on conflict (id) do nothing;
end $function$;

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
  insert into private.note_inbox as n (id, person_id, company_id, kind, said_at, clock, key_hash, delivered_by, site_id, phone_key)
  values (p_id, v_person, v_company, left(p_kind, 40), p_said, case when not v_long then p_clock end, v_hash, case when v_uid <> v_person then v_uid end,
          private.note_site(p_data, v_person, v_company), coalesce(note_open.phone_key, private.try_uuid(p_data ->> 'p_phone_key')))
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
begin
  select * into o from private.note_open(p_id, p_kind, p_data, p_said, p_clock, p_key, p_owner);
  if o.done or (o.note).id is null then
    return jsonb_strip_nulls(jsonb_build_object('answer', o.answer, 'reason', o.reason, 'wait_s', o.wait_s));
  end if;
  -- 7 y 8. Entra a nombre de su dueño, con la respuesta y los avisos de siempre.
  select * into r from private.note_run(o.note, p_data, o.answer, o.reason);
  update private.note_inbox n
     set answer = r.answer, reason = left(r.reason, 500), code = r.code, tries = n.tries + 1, first_failed_at = r.failed_at, told_failing = r.told,
         -- Se escribe con el primer "no", antes de que alguien corrija la causa.
         unassigned = r.answer = 'por_revisar' and n.site_id is not null and coalesce(p_data ->> 'p_kind', '') in ('shift_start', 'reception')
                      and exists (select 1 from private.post_entry(n.person_id, n.site_id, n.at) e where e.code = 'none'),
         body = case when r.answer in ('no_aplicada', 'por_revisar') and pg_column_size(p_data) <= 32768 then p_data - 'p_ticket' end
   where n.id = p_id;
  -- Con la llave no se lee nada: solo si entró y por qué.
  return jsonb_strip_nulls(jsonb_build_object('answer', r.answer, 'reason', r.reason)) || case when p_key is null and r.result is not null then jsonb_build_object('result', r.result) else '{}' end;
end $$;

create or replace function private.note_cleanup() returns void
language sql security definer set search_path = ''
as $$
  update private.note_inbox set body = null where (answer = 'no_aplicada' or answer = 'aplicada' and resolved_at is not null) and body is not null and arrived_at < now() - interval '90 days';
  delete from private.note_inbox where answer = 'aplicada' and resolved_at is null and sure and arrived_at < now() - interval '90 days'
    and (photo_path is null or photo_deleted_at is not null or private.note_photo_used(photo_path));
  delete from private.note_keys where least(closed_at, issued_at + interval '30 days') < now() - interval '30 days';
$$;

create or replace function public.report_op_saved(p_id uuid, p_saved_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v public.alerts%rowtype;
begin
  select a.* into v from public.alerts a
   where a.id = private.op_retry_alert(p_id);
  if not found then return false; end if;
  return private.op_alert_done(v.id, 'Se guardó a las ' || private.hora(v.company_id, (select t.at from private.note_take('op_saved', p_id, v.site_id, p_saved_at) t)) || '. No se perdió.');
end $function$;

-- ───────────────────────── 4. Lo que ve y toca quien revisa ─────────────────────────
create function public.note_apply(p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' set statement_timeout = '8s' set lock_timeout = '1s'
as $$
declare
  v_uid uuid := (select auth.uid());
  n private.note_inbox%rowtype;
  c record;
  r record;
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
  -- Si no hay lugar no se hace fila: el renglón queda como estaba y la pantalla lo repite.
  if not private.note_turn(n.company_id) then return jsonb_build_object('answer', 'otra_vez', 'wait_s', 5); end if;
  select * into r from private.note_run(n, n.body, p_send => false);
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
  insert into public.audit_log (company_id, actor, action, target_user, detail) values (n.company_id, v_uid, 'note_applied', n.person_id, n.kind || ' · ' || p_id);
  return jsonb_build_object('answer', 'aplicada');
end $$;
comment on function public.note_apply is 'El botón "Aplicar": guarda una anotación por revisar a nombre de su dueño y con su hora, por las mismas reglas. Queda quién la tocó.';

create function public.note_leave(p_id uuid, p_why text) returns jsonb
language plpgsql security definer set search_path = '' set lock_timeout = '1s'
as $$
declare
  n private.note_inbox%rowtype;
begin
  select * into n from private.note_inbox x where x.id = p_id for update;
  if n.id is null or not (select c.leaves from private.note_can(n.company_id, n.site_id, n.kind, private.try_uuid(n.body ->> 'p_alert_id'), n.resolved_at is not null) c) then
    raise exception 'Solo la administración puede dejar un registro sin aplicar.' using errcode = '42501';
  end if;
  if length(regexp_replace(coalesce(p_why, ''), '[^[:alpha:]]', '', 'g')) < 5 then
    raise exception 'Escriba por qué no se aplica (5 letras o más).' using errcode = '22023';
  end if;
  if n.answer is distinct from 'por_revisar' or n.resolved_at is not null then
    return jsonb_build_object('answer', 'ya', 'message', coalesce((select p.full_name from public.profiles p where p.id = n.resolved_by)
      || case when n.answer = 'aplicada' then ' ya lo aplicó a las ' else ' ya lo dejó sin aplicar a las ' end || private.hora(n.company_id, n.resolved_at) || '.', 'Este registro ya no está por revisar.'));
  end if;
  update private.note_inbox x
     set resolved_by = (select auth.uid()), resolved_role = private.acting_role(n.site_id), resolved_at = now(), resolved_why = left(btrim(p_why), 300)
   where x.id = p_id;
  insert into public.audit_log (company_id, actor, action, target_user, detail) values (n.company_id, (select auth.uid()), 'note_left', n.person_id, n.kind || ' · ' || p_id || ' · ' || left(btrim(p_why), 300));
  return jsonb_build_object('answer', 'sin_aplicar');
end $$;
comment on function public.note_leave is '"Dejarlo sin aplicar": sale de por revisar y queda completa en Resueltos, con quién y por qué. Solo administración.';

create function public.notes_review_count(p_company uuid default null) returns int
language sql stable security definer set search_path = ''
as $$
  select coalesce(sum(g.n), 0)::int
    from (select x.company_id, x.site_id, x.kind, private.try_uuid(x.body ->> 'p_alert_id') as alert, count(*) as n from private.note_inbox x
           where x.answer = 'por_revisar' and x.resolved_at is null
             and x.company_id = any (array(select c.id from public.companies c where c.id = coalesce(p_company, c.id) and (c.id = (select private.user_company()) or private.is_admin_of(c.id))))
           group by 1, 2, 3, 4) g
   cross join lateral private.note_can(g.company_id, g.site_id, g.kind, g.alert, false) c where c.sees
$$;
comment on function public.notes_review_count is 'Cuántos registros por revisar puede ver quien pregunta. Se pide al abrir el inicio, nunca en la recarga de cada pocos segundos.';

create function public.notes_to_review(p_site uuid default null, p_shift uuid default null, p_done boolean default false, p_company uuid default null)
returns table (id uuid, company_id uuid, person_id uuid, person text, site_id uuid, site text, kind text, data jsonb, said_at timestamptz, at timestamptz, sure boolean, arrived_at timestamptz, has_photo boolean,
  delivered_by text, why text, fix text, can_load_shift boolean, can_apply boolean, can_leave boolean, unassigned boolean, resolved_by text, resolved_same boolean, resolved_at timestamptz, resolved_why text, applied boolean, case_id uuid)
language sql stable security definer set search_path = ''
as $$
  -- Con un turno: lo de esa persona a esa hora, resuelto o no. Sin él: lo que falta revisar, o con p_done lo último resuelto.
  -- De lo anotado sale solo lo que hace falta para reconocerlo: nunca el número de documento ni una llave.
  with falta as materialized (
    select x as n, private.try_uuid(x.body ->> 'p_alert_id') as alert, x.answer = 'por_revisar' and x.resolved_at is not null as dejada from private.note_inbox x left join public.shifts sh on sh.id = p_shift
     where x.company_id = any (array(select c.id from public.companies c where c.id = coalesce(p_company, c.id) and (c.id = (select private.user_company()) or private.is_admin_of(c.id))))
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
comment on function public.notes_to_review is 'Los registros por revisar que puede ver quien pregunta, con qué le toca corregir; o lo ya resuelto. Solo lectura.';

revoke all on function private.note_site(jsonb, uuid, uuid), private.note_can(uuid, uuid, text, uuid, boolean), private.note_verdict(text, text, jsonb, boolean, text), private.note_kinds(), private.op_alert_done(uuid, text, uuid),
  private.note_run(private.note_inbox, jsonb, text, text, boolean), private.note_fix(private.note_inbox, boolean, boolean) from public, anon, authenticated;
revoke all on function public.note_apply(uuid), public.note_leave(uuid, text), public.notes_review_count(uuid), public.notes_to_review(uuid, uuid, boolean, uuid) from public, anon;
grant execute on function public.note_apply(uuid), public.note_leave(uuid, text), public.notes_review_count(uuid), public.notes_to_review(uuid, uuid, boolean, uuid) to authenticated;
set local check_function_bodies = on;
