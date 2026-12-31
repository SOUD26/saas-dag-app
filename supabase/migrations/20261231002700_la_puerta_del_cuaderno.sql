-- Una sola puerta para lo que el teléfono tenía guardado. Diseño: docs/disenos/la-puerta-del-cuaderno.md. Pruebas: supabase/tests/puerta_*.sql,
-- supabase/tests/dos_conexiones/puerta_a_la_vez.sh, vuelta_de_muchos.sh y publicar_con_gente_adentro.sh, y una_regla_un_dueno.sql.
--
-- Causa: lo guardado sube con la sesión de quien lo anotó, y el teléfono tiene una sola. Con la app cerrada, o cuando ya entró otra persona,
-- no hay con qué subirlo.
-- Corrección: con qué identidad sube no se decidía en ningún lugar y queda en 1 (private.note_key_owner). Si un "no" es para siempre se decide en
-- 2 listas del teléfono y queda en 1 (private.note_verdict); esas dos se borran en la parte 3, cuando el teléfono empiece a usar la puerta.
--
-- Solo servidor: ningún teléfono la llama todavía. El pánico, el latido y el recorrido no pasan por aquí.

-- ───────────────────────── 1. Dónde se guarda ─────────────────────────
create table private.note_keys (
  key_hash text primary key,
  person_id uuid not null references public.profiles(id) on delete cascade,
  company_id uuid not null references public.companies(id) on delete cascade,
  phone_key uuid not null,
  entered_at timestamptz not null,
  issued_at timestamptz not null default now(),
  closed_at timestamptz,
  closed_why text
);
create index note_keys_phone_idx on private.note_keys (company_id, phone_key, entered_at);
create index note_keys_person_idx on private.note_keys (person_id);
alter table private.note_keys enable row level security;
revoke all on private.note_keys from public, anon, authenticated;
comment on table private.note_keys is 'Llaves del cuaderno: solo entregan lo que una persona anotó en un teléfono durante una entrada. Aquí está solo su huella (SHA-256). La lee para decidir solo private.note_key_owner y la cierra solo private.note_key_close.';

create table private.note_inbox (
  id uuid primary key,
  person_id uuid not null,
  company_id uuid not null references public.companies(id) on delete cascade,
  kind text not null,
  said_at timestamptz not null,
  clock jsonb,
  arrived_at timestamptz not null default now(),
  sure boolean not null default false,
  answer text check (answer in ('aplicada', 'no_aplicada', 'por_revisar', 'espera', 'otra_vez')),
  reason text,
  tries int not null default 0,
  first_failed_at timestamptz,
  told_failing boolean not null default false,
  key_hash text,
  delivered_by uuid,
  photo_bucket text,
  photo_path text,
  photo_deleted_at timestamptz,
  body jsonb
);
create index note_inbox_key_idx on private.note_inbox (key_hash, arrived_at) where key_hash is not null;
create index note_inbox_delivered_idx on private.note_inbox (delivered_by, arrived_at) where delivered_by is not null;
create index note_inbox_company_idx on private.note_inbox (company_id);
create index note_inbox_old_idx on private.note_inbox (arrived_at) where answer in ('aplicada', 'no_aplicada');
create index note_inbox_photo_idx on private.note_inbox (photo_path) where photo_path is not null;
alter table private.note_inbox enable row level security;
revoke all on private.note_inbox from public, anon, authenticated;
comment on table private.note_inbox is 'Qué mandó el teléfono por la puerta y qué se le contestó: un renglón por anotación. De qué registro no se pudo comprobar la hora lo dice private.note_receipts.';
comment on column private.note_inbox.person_id is 'De quién es. Sin llave a profiles: una garita es un aparato, no una persona.';
comment on column private.note_inbox.delivered_by is 'Quién la entregó con su propia sesión, si no fue su dueño.';
comment on column private.note_inbox.sure is 'Si la hora dicha se pudo comprobar, sin el piso de "Llegué": con ella se decide si la llave vale. De qué registro hay duda lo dice private.note_receipts.';
comment on column private.note_inbox.body is 'Lo que decía, solo si no se aplicó o está por revisar. Nunca lleva la llave del pánico.';

-- ───────────────────────── 2. Las dueñas ─────────────────────────
create function private.note_key_owner(p_key text, p_at timestamptz default null, p_sure boolean default null, p_clock jsonb default null,
  out answer text, out person_id uuid, out company_id uuid, out phone_key uuid, out key_hash text)
language plpgsql stable security definer set search_path = ''
as $$
declare
  k private.note_keys%rowtype;
  v_next timestamptz;  -- cuándo entró otra persona en ese teléfono
begin
  answer := 'espera';
  if p_key is null or p_key !~ '^[0-9a-f]{64}$' then return; end if;
  -- Fila 1: no existe, tiene más de 30 días, o la empresa está desactivada. Fila 2: la cerraron.
  select x.* into k from private.note_keys x
    join public.companies c on c.id = x.company_id and c.active
    join public.profiles p on p.id = x.person_id and p.active
   where x.key_hash = encode(extensions.digest(p_key, 'sha256'), 'hex') and x.issued_at > now() - interval '30 days' and x.closed_at is null;
  if not found then return; end if;
  -- Fila 3: sin el contador ni el último contacto, nada respalda la hora.
  if coalesce(p_clock ->> 'age_s', p_clock ->> 'good_at') is null then return; end if;
  person_id := k.person_id; company_id := k.company_id; phone_key := k.phone_key; key_hash := k.key_hash;
  if p_at is null then answer := 'vale'; return; end if;  -- la primera pregunta: todavía no hay hora
  select min(o.entered_at) into v_next from private.note_keys o
   where o.company_id = k.company_id and o.phone_key = k.phone_key and o.person_id <> k.person_id and o.entered_at > k.entered_at;
  answer := case
    when v_next is not null and p_sure and p_at >= k.entered_at and p_at < v_next and now() <= v_next + interval '48 hours' then 'vale'  -- fila 4
    when v_next is not null then 'por_revisar'                                                                                        -- fila 5
    when p_sure and p_at >= k.entered_at then 'vale'                                                                                  -- fila 6
    else 'espera' end;                                                                                                                -- fila 7
end $$;
comment on function private.note_key_owner is 'Única que dice de quién es una llave del cuaderno y si vale para una hora: las siete filas de docs/disenos/la-puerta-del-cuaderno.md. Sin hora contesta solo las filas 1 a 3.';

create function private.note_verdict(p_group text, p_code text, p_result jsonb default null) returns text
language sql immutable set search_path = ''
as $$
  -- Lo que hoy hace el teléfono con cada respuesta. Nulo: no es de esta anotación, falla la llamada entera.
  select case
    when p_code is null and p_group = 'cubrir' and p_result ->> 'need_key' = 'true' then 'espera'
    when p_code is null and p_group = 'cubrir' and p_result ->> 'ok' = 'false' then 'no_aplicada'
    when p_code is null then 'aplicada'
    when left(p_code, 2) in ('08', '25', '53', '57', '58') then null
    when p_code in ('42501', 'P0001') then case when p_group = 'cubrir' then 'no_aplicada' else 'espera' end
    when p_code in ('22023', '22P02', '23503') then 'no_aplicada'
    when p_code in ('23505', '23514') and p_group <> 'cubrir' then 'no_aplicada'
    else 'otra_vez' end
$$;
comment on function private.note_verdict is 'Única que dice si un "no" de la base es para siempre, si espera o si se intenta otra vez.';

create function private.note_kinds() returns table(kind text, grp text, roles text[], tells boolean, bucket text)
language sql immutable set search_path = ''
as $$
  -- grp: con qué lista de respuestas se lee. tells: si un "no" le avisa al supervisor, como hoy. bucket: si lleva foto, en qué carpeta.
  select v.kind, v.grp, v.roles, v.tells, v.bucket from (values
    ('verification',       'guarda', '{guard}'::text[], true,  null::text),
    ('handover',           'guarda', '{guard}', true,  null),
    ('rotate',             'guarda', '{guard}', true,  null),
    ('entry',              'guarda', '{guard}', true,  null),
    ('exit',               'guarda', '{guard}', true,  null),
    ('log',                'guarda', '{guard}', true,  null),
    ('incident',           'guarda', '{guard}', true,  null),
    ('evidence',           'guarda', '{guard}', false, null),
    ('patrol_scan',        'guarda', '{guard}', true,  null),
    ('report_cannot',      'guarda', '{guard}', true,  null),
    ('alert_reply',        'guarda', '{guard}', true,  null),
    ('fault_reply',        'guarda', '{guard}', true,  null),
    ('return_answer',      'guarda', '{guard}', true,  null),
    ('consequence_answer', 'guarda', '{guard}', true,  null),
    ('clock_jump',         'guarda', '{guard}', true,  null),
    ('photo',              'guarda', '{guard}', true,  'visitor_docs'),
    ('log_photo',          'guarda', '{guard}', true,  'incident_photos'),
    ('verif_photo',        'guarda', '{guard}', true,  'incident_photos'),
    ('report',             'guarda', '{guard}', true,  'photo_reports'),
    ('patrol_photo',       'guarda', '{guard}', true,  'patrol_photos'),
    ('gate_entry',         'guarda', '{gate}',  false, null),
    ('gate_exit',          'guarda', '{gate}',  false, null),
    ('gate_photo',         'guarda', '{gate}',  false, 'visitor_docs'),
    ('cover_arrive',       'cubrir', '{guard,supervisor,company_admin}', false, null),
    ('cover_cant',         'cubrir', '{guard,supervisor,company_admin}', false, null),
    ('cover_delay',        'cubrir', '{guard,supervisor,company_admin}', false, null),
    ('cover_photo',        'cubrir', '{guard,supervisor,company_admin}', false, 'incident_photos')
  ) v(kind, grp, roles, tells, bucket)
$$;
comment on function private.note_kinds is 'Única lista de lo que se puede guardar para después, con quién puede mandar cada cosa.';

create function private.note_turn(p_company uuid) returns boolean
language plpgsql volatile set search_path = ''
as $$
begin
  -- 2 a la vez por empresa y 4 en total. El lugar se suelta solo al terminar la llamada. Si no hay, contesta en el acto: nadie hace fila.
  -- De uno en uno y saliendo en cuanto hay lugar: una llamada nunca ocupa dos.
  for i in 1..2 loop
    if pg_try_advisory_xact_lock(hashtext('note_turn'), hashtext(p_company || '|' || i)) then
      for j in 1..4 loop
        if pg_try_advisory_xact_lock(hashtext('note_turn_all'), j) then return true; end if;
      end loop;
      return false;
    end if;
  end loop;
  return false;
end $$;
comment on function private.note_turn is 'Única que dice si hay lugar para otra anotación. El pánico no la pregunta.';

create function private.note_photo_used(p_path text) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.site_log l where l.photo_path = p_path)
      or exists (select 1 from public.access_entries e where e.doc_photo_path = p_path)
      or exists (select 1 from public.shift_verifications v where v.photo_path = p_path)
      or exists (select 1 from public.patrol_scans s where s.photo_path = p_path)
      or exists (select 1 from public.photo_tasks t where t.photo_path = p_path)
      or exists (select 1 from private.site_entry_scans x where x.photo_path = p_path)
      or exists (select 1 from public.alerts a where a.photo_path = p_path)
$$;
comment on function private.note_photo_used is 'Única que dice si algún registro usa esa foto. La que nadie usa se borra a los 90 días.';

create function private.note_photo_path(p_id uuid, p_kind text, p_data jsonb, p_person uuid, p_company uuid) returns text
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_site uuid := private.try_uuid(split_part(p_data ->> 'path', '/', 2));
  v_ref uuid := private.try_uuid(split_part(split_part(p_data ->> 'path', '/', 3), '.', 1));
  v_path text;
begin
  -- Las rutas de hoy: empresa, sitio e id del registro que lleva la foto.
  if v_ref is null or not exists (select 1 from public.sites s where s.id = v_site and s.company_id = p_company) then return null; end if;
  -- La foto pedida la pueden mandar dos guardas: va con el id de la anotación, que nace en el teléfono, y así nadie ocupa el lugar de otro.
  if p_kind = 'report' then
    if not exists (select 1 from public.photo_tasks t where t.id = v_ref and t.site_id = v_site) then return null; end if;
    v_ref := p_id;
  end if;
  v_path := p_company || '/' || v_site || '/' || v_ref || '.jpg';
  -- Ese id ya es de algo que hizo otra persona.
  if exists (select 1 from private.note_inbox n where (n.id = v_ref or n.photo_path = v_path) and n.person_id <> p_person)
     or exists (select 1 from public.site_log l where l.id = v_ref and l.author_id is distinct from p_person)
     or exists (select 1 from public.access_entries e left join public.devices d on d.id = e.entry_device_id
                 where e.id = v_ref and e.entered_by is distinct from p_person and d.auth_user_id is distinct from p_person)
     or exists (select 1 from public.shift_verifications v where v.client_id = v_ref and v.guard_id is distinct from p_person)
     or exists (select 1 from public.patrol_scans x where x.id = v_ref and x.guard_id is distinct from p_person)
     or exists (select 1 from private.site_entry_scans x where x.id = v_ref and x.user_id is distinct from p_person) then
    return null;
  end if;
  return v_path;
end $$;
comment on function private.note_photo_path is 'Única que dice en qué archivo va la foto de una anotación. Nulo: ese lugar es de otra persona o no es de su empresa.';

create function private.note_said(p_body text, p_company uuid, p_at timestamptz, p_said timestamptz, p_sure boolean, p_late boolean) returns text
language sql stable set search_path = ''
as $$
  -- Al mensaje que llega tarde se le agrega a qué hora se escribió. Su renglón lleva la hora de llegada, porque de ella sale si está sin leer.
  -- Si no cabe en los 600 del mensaje, no se le corta nada: la hora queda en la bitácora y en lo recibido.
  select case when p_late and length(p_body || t.x) <= 600 then p_body || t.x else p_body end
    from (select case when p_sure then ' (escrito a las ' || private.hora(p_company, p_at) || ')'
                      else ' (su teléfono marcaba las ' || private.hora(p_company, p_said) || ', sin comprobar)' end as x) t
$$;
comment on function private.note_said is 'Única que le agrega a un mensaje del guarda la hora en que lo escribió, cuando llega tarde.';

-- ───────────────────────── 3. La hora ─────────────────────────
create function private.note_current() returns setof private.note_inbox
language sql stable security definer set search_path = ''
as $$
  select n.* from private.note_inbox n where n.id = nullif(current_setting('saas.note', true), '')::uuid and n.person_id = (select auth.uid())
$$;
comment on function private.note_current is 'Única que lee cuál es la anotación que la puerta está guardando en esta llamada, si es de quien la hace. Sin puerta, ninguna.';

create function private.note_read(p_said timestamptz, p_clock jsonb default null, p_floor timestamptz default null, p_now timestamptz default now(),
  out at timestamptz, out decides_at timestamptz, out sure boolean, out said timestamptz, out late boolean, out told timestamptz, out clock jsonb)
language sql stable security definer set search_path = ''
as $$
  -- Con una anotación en curso vale lo que trajo la puerta; sin ella, lo que recibió la función. En el primer intento "ahora" es el de cada
  -- función; desde el segundo, cuando entró el primero.
  -- told y clock: la hora y el reloj que se usaron, tal como los dijo el teléfono, para la constancia.
  select h.at, h.decides_at, h.sure, h.said, h.late, case when n.id is null then p_said else n.said_at end, case when n.id is null then p_clock else n.clock end
    from (select 1) uno
    left join private.note_current() n on true
    cross join lateral private.note_hour(case when n.id is null then p_said else n.said_at end, case when n.id is null then p_clock else n.clock end,
      p_floor, case when n.id is null or n.arrived_at = now() then p_now else n.arrived_at end) h
$$;
comment on function private.note_read is 'Le lleva a private.note_hour la hora y el reloj de lo que se está guardando: los de la puerta si vino por ahí, o los que recibió la función.';

-- Las que preguntan la hora: misma pregunta, a private.note_read. Sin puerta contesta lo mismo. Las tres respuestas del guarda no recibían
-- ninguna hora: por la puerta llevan la del toque.
CREATE OR REPLACE FUNCTION private.note_take(p_kind text, p_ref uuid, p_site uuid, p_said timestamp with time zone, p_clock jsonb DEFAULT NULL::jsonb, p_floor timestamp with time zone DEFAULT NULL::timestamp with time zone, p_now timestamp with time zone DEFAULT now(), OUT at timestamp with time zone, OUT decides_at timestamp with time zone, OUT sure boolean, OUT said timestamp with time zone, OUT late boolean)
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
begin
  select h.at, h.decides_at, h.sure, h.said, h.late, h.told, h.clock into at, decides_at, sure, said, late, v_told, v_clock from private.note_read(p_said, p_clock, p_floor, p_now) h;
  if sure then return; end if;
  select s.id, s.company_id into v_site, v_company from public.sites s where s.id = p_site;
  -- El mismo envío otra vez no hace otro renglón.
  insert into private.note_receipts (id, person_id, company_id, site_id, kind, ref_id, said_at, clock)
  values (md5(concat_ws('|', 'note', v_uid, p_kind, p_ref, extract(epoch from v_told)))::uuid, v_uid, coalesce(v_company, private.user_company()),
          v_site, p_kind, p_ref, v_told, v_clock)
  on conflict (id) do nothing;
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
  select t.decides_at, t.sure into v_at, v_sure from private.note_read(v_tap, p_clock, v_sent) t;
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
  select t.decides_at into v_tap from private.note_read(p_happened_at, p_clock, null, v_now) t;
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
  select x.decides_at into v_tap from private.note_read(p_happened_at, p_clock, null, v_now) x;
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
  select t.at, t.late, t.late and not t.sure into v_at, v_late, v_stale from private.note_read(p_happened_at) t;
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
  select t.at into v_at from private.note_read(p_happened_at) t;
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

CREATE OR REPLACE FUNCTION public.alert_reply(p_alert_id uuid, p_body text, p_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_body text := left(private.norm_text(p_body), 600);
  v_msg uuid := coalesce(p_id, gen_random_uuid());
  v_n int;
  u uuid;
  v_site text;
  v_closed boolean;
  h record;                -- a qué hora la escribió
begin
  if v_body is null or v_body = '' then
    raise exception 'escribe la respuesta' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or a.guard_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_closed := a.case_state = 'closed';
  -- La cola del teléfono puede repetir el envío: ya estaba.
  if exists (select 1 from public.alert_messages m where m.id = v_msg) then return jsonb_build_object('ok', true, 'closed', v_closed); end if;
  if v_closed then
    v_body := left('Después del cierre: ' || v_body, 600);
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  select * into h from private.note_take('alert_reply', v_msg, a.site_id, null);
  v_body := private.note_said(v_body, a.company_id, h.at, h.said, h.sure, h.late);
  insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (v_msg, a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'guard_reply', v_body)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return jsonb_build_object('ok', true, 'closed', v_closed);
  end if;
  if not v_closed then
    update public.alerts set guard_reply_at = h.at where id = a.id;
  end if;
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at, offline)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, 'Guarda', 'respuesta',
            left(a.title || ' · ' || v_body, 2000), h.at, h.late);
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select * from private.alert_first_people(a) loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        '💬 ' || coalesce(v_name, 'El guarda') || ' (Guarda): ' || left(v_body, 80),
        coalesce(v_site || ' · ', '') || a.title || case when v_closed then ' (caso cerrado)' else '' end,
        'alert_reply:' || v_msg::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '6 hours');
    end loop;
  exception when others then
    raise warning 'alert_reply push: %', sqlerrm;
  end;
  return jsonb_build_object('ok', true, 'closed', v_closed);
end $function$;

CREATE OR REPLACE FUNCTION public.fault_reply(p_alert_id uuid, p_body text, p_id uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_body text := left(private.norm_text(p_body), 600);
  v_msg uuid := coalesce(p_id, gen_random_uuid());
  v_n int;
  v_hears text;
  v_site text;
  h record;                -- a qué hora la escribió
  u uuid;
begin
  if v_body is null or length(v_body) < 3 then
    raise exception 'escribe tu versión' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or a.guard_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_hears := private.fault_hears(a);
  if v_hears is null then
    raise exception 'este caso no tiene una falta por decidir ni registrada' using errcode = '22023';
  end if;
  -- La cola del teléfono puede repetir el envío: el mismo mensaje no cuenta dos veces.
  if exists (select 1 from public.alert_messages m where m.id = v_msg) then return; end if;
  if private.fault_replies_left(a.id, v_uid) = 0 then
    raise exception '%', case when v_hears = 'pending' then 'ya dio su versión 3 veces (es el máximo). La administración ya la tiene y podrá responder otra vez cuando decida'
                              else 'ya dio su versión 3 veces en esta falta (es el máximo)' end using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  select * into h from private.note_take('fault_reply', v_msg, a.site_id, null);
  v_body := private.note_said(v_body, a.company_id, h.at, h.said, h.sure, h.late);
  insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (v_msg, a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'fault_reply', v_body)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  -- Mientras falta decidir no le avisa al teléfono de nadie: la administración la lee en el caso (decidir no suena ni urge, regla base 36).
  if v_n = 0 or v_hears <> 'decided' then return; end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select * from private.fault_reply_recipients(a.id) loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        'El guarda dio su versión de una falta: ' || a.title,
        coalesce(v_site || ' · ', '') || coalesce(v_name || ': ', '') || left(v_body, 120),
        'fault_reply:' || v_msg::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '24 hours');
    end loop;
  exception when others then
    raise warning 'fault_reply push: %', sqlerrm;
  end;
end $function$;

CREATE OR REPLACE FUNCTION public.case_consequence_answer(p_alert_id uuid, p_action text, p_comment text DEFAULT NULL::text, p_id uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  c public.case_consequences%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_comment text := left(private.norm_text(p_comment), 600);
  v_site text;
  u uuid;
  h record;                -- a qué hora la contestó
begin
  if p_action is null or p_action not in ('sign', 'disagree') then
    raise exception 'acción no válida' using errcode = '22023';
  end if;
  if p_action = 'disagree' and (v_comment is null or length(v_comment) < 3) then
    raise exception 'escribe tu versión: por qué no estás de acuerdo' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for no key update;
  if not found or a.guard_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into c from public.case_consequences where alert_id = a.id for update;
  if not found or c.state in ('void', 'no_action') then
    raise exception 'esta consecuencia ya no está vigente' using errcode = '22023';
  end if;
  -- Idempotente (la cola del teléfono puede repetir el envío).
  if (p_action = 'sign' and c.state = 'signed')
     or (p_action = 'disagree' and c.state = 'disagreed' and private.consequence_disagreement(a.id) is not distinct from v_comment) then
    return;
  end if;
  if c.state = 'signed' then
    raise exception 'ya firmaste esta consecuencia' using errcode = '22023';
  end if;
  if p_action = 'disagree' and private.fault_replies_left(a.id, v_uid) = 0 then
    raise exception 'ya dio su versión 3 veces en esta falta (es el máximo)' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  select * into h from private.note_take('consequence_answer', coalesce(p_id, a.id), a.site_id, null);

  update public.case_consequences
     set state = case when p_action = 'sign' then 'signed' else 'disagreed' end,
         answered_at = h.at
   where id = c.id;
  insert into public.case_consequence_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                              actor_role, consequence_kind, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, case when p_action = 'sign' then 'signed' else 'disagreed' end,
          v_uid, v_name, 'guard', c.kind, v_comment);
  if p_action = 'disagree' then
    insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (coalesce(p_id, gen_random_uuid()), a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'fault_reply',
            private.note_said(left('No estoy de acuerdo con la consecuencia: ' || v_comment, 600), a.company_id, h.at, h.said, h.sure, h.late))
    on conflict (id) do nothing;
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select * from private.fault_reply_recipients(a.id) loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        case when p_action = 'sign' then 'El guarda firmó una consecuencia' else 'El guarda no está de acuerdo con una consecuencia' end,
        coalesce(v_site || ' · ', '') || coalesce('Caso' || nullif(private.case_ref(a.case_no), ''), a.title) || ' · ' || coalesce(v_name, ''),
        'case_consequence_answer:' || c.id::text || ':' || p_action || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '24 hours');
    end loop;
  exception when others then
    raise warning 'case_consequence_answer push: %', sqlerrm;
  end;
end $function$;

-- ───────────────────────── 5. Las llaves: nacen y se cierran ─────────────────────────
create function public.note_key_issue(p_phone_key uuid, p_entered_at timestamptz, p_clock jsonb default null) returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_token text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  if not exists (select 1 from private.note_kinds() k where private.user_role()::text = any (k.roles)) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_phone_key is null or p_entered_at is null then
    raise exception 'falta el teléfono o la hora de entrada' using errcode = '22023';
  end if;
  -- Una por entrada: nadie entra 50 veces en un día. Quien la pide sigue sin llave: esto nunca frena su entrada.
  if (select count(*) from private.note_keys k where k.person_id = v_uid and k.issued_at > now() - interval '24 hours') >= 50 then
    raise exception 'este usuario ya entró demasiadas veces hoy' using errcode = 'P0001';
  end if;
  -- La hora en que entró, si se pudo comprobar; si no, la de este momento.
  insert into private.note_keys (key_hash, person_id, company_id, phone_key, entered_at)
  select encode(extensions.digest(v_token, 'sha256'), 'hex'), v_uid, private.user_company(), p_phone_key, h.decides_at
    from private.note_hour(p_entered_at, p_clock) h;
  return v_token;
end $$;
comment on function public.note_key_issue is 'Entrega la llave del cuaderno de quien entró en este teléfono. Exige su sesión. En la base queda solo la huella.';

create function private.note_key_close(p_why text, p_person uuid default null, p_company uuid default null, p_phone_key uuid default null) returns void
language sql security definer set search_path = ''
as $$
  update private.note_keys k set closed_at = now(), closed_why = p_why
   where k.closed_at is null and (k.person_id = p_person or (k.company_id = p_company and k.phone_key = p_phone_key))
$$;
comment on function private.note_key_close is 'Única que cierra llaves del cuaderno: las de una persona en todos sus teléfonos, o las de todos en un teléfono de esa empresa.';

CREATE OR REPLACE FUNCTION public.password_reset_effects(p_caller uuid, p_target uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  t public.profiles%rowtype;
  d record;
  r record;
  v_id uuid := gen_random_uuid();
begin
  perform public.authorize_user_management(p_caller, p_target);
  select * into t from public.profiles where id = p_target;
  perform private.note_key_close('clave_cambiada', p_person => p_target);

  perform private.push_enqueue(p_target, t.company_id, 'session_revoked', 'Su clave cambió',
    'Vuelva a entrar con la clave nueva. Su turno y lo pendiente se conservan.',
    'session_revoked:' || v_id, '{}'::jsonb, interval '1 day');

  for d in select s.company_id, s.name as site_name, h.site_id, h.post_id, h.post_name from private.guard_post_held(p_target) h join public.sites s on s.id = h.site_id where not h.covering loop
    for r in
      select ss.supervisor_id as uid from public.supervisor_sites ss
        join public.profiles p on p.id = ss.supervisor_id and p.active
       where ss.site_id = d.site_id
      union
      select p.id from public.profiles p
       where p.company_id = d.company_id and p.role = 'company_admin' and p.active
         and not exists (select 1 from public.supervisor_sites ss2
                           join public.profiles p2 on p2.id = ss2.supervisor_id and p2.active
                          where ss2.site_id = d.site_id)
    loop
      perform private.push_enqueue(r.uid, d.company_id, 'relief_password',
        'Clave cambiada en turno: ' || d.site_name,
        'Se cambió la clave de ' || coalesce(t.full_name, 'un guarda') || ' durante su turno en ' || d.post_name ||
        '. Confirme quién cubre.',
        'pwd_duty:' || v_id || ':' || r.uid, jsonb_build_object('site_id', d.site_id, 'post_id', d.post_id),
        interval '2 hours');
    end loop;
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION private.on_account_deactivated()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not (old.active and not new.active) then return null; end if;
  -- Sesiones: el teléfono deja de poder renovar su boleto y la app lo detecta (getUser) y cierra la sesión.
  delete from auth.sessions where user_id = new.id;
  -- Y sus llaves de pánico sin sesión: una cuenta dada de baja no queda con ningún camino abierto (Isaac, 2026-12-18).
  delete from private.panic_tickets where guard_id = new.id;
  perform private.note_key_close('baja', p_person => new.id);
  begin
    perform private.push_enqueue(new.id, new.company_id, 'session_revoked', 'Su cuenta fue desactivada',
      'La empresa desactivó su cuenta. Su sesión se cerró en este teléfono.',
      'deactivated:' || new.id::text || ':' || extract(epoch from now())::bigint::text, '{}'::jsonb, interval '1 day');
  exception when others then
    raise warning 'on_account_deactivated aviso: %', sqlerrm;  -- el aviso es extra: la baja y el cierre siguen
  end;
  -- clock_timestamp: el cierre va después de cualquier registro del guarda de esta misma transacción.
  perform private.close_duty_on_deactivation(new.id, (select auth.uid()), clock_timestamp());
  return null;
end $function$;

CREATE OR REPLACE FUNCTION public.phone_decide(p_id uuid, p_approve boolean, p_label text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v public.company_phones%rowtype;
begin
  select * into v from public.company_phones where id = p_id;
  if not found or not coalesce(private.is_admin_of(v.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  update public.company_phones
     set status = case when p_approve then 'approved' else 'revoked' end,
         label = coalesce(left(nullif(trim(p_label), ''), 80), label),
         decided_by = (select auth.uid()), decided_at = now()
   where id = p_id;
  if not p_approve then perform private.note_key_close('telefono_quitado', p_company => v.company_id, p_phone_key => v.phone_key); end if;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v.company_id, (select auth.uid()), case when p_approve then 'phone_approved' else 'phone_revoked' end, p_id::text);
end $function$;

CREATE OR REPLACE FUNCTION public.phone_key_link(p_new uuid, p_old uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  -- Es el mismo aparato: se mueven las llaves de todos los que entraron en él, o la base no vería quién entró después de quién.
  update private.note_keys set phone_key = p_new where company_id = v_co and phone_key = p_old;
  if v_n > 0 then
    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (v_co, v_uid, 'phone_key_linked', v_uid, 'Teléfono registrado pasa a identidad estable (' || p_old::text || ' -> ' || p_new::text || ')');
  end if;
  return jsonb_build_object('linked', v_n);
end $function$;

-- ───────────────────────── 6. La puerta ─────────────────────────
create function private.note_open(p_id uuid, p_kind text, p_data jsonb, p_said timestamptz, p_clock jsonb, p_key text, p_owner uuid,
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
  insert into private.note_inbox as n (id, person_id, company_id, kind, said_at, clock, key_hash, delivered_by)
  values (p_id, v_person, v_company, left(p_kind, 40), p_said, case when not v_long then p_clock end, v_hash, case when v_uid <> v_person then v_uid end)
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
  update private.note_inbox n set sure = h.sure, photo_bucket = coalesce(n.photo_bucket, t.bucket), photo_path = coalesce(n.photo_path, v_path)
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
comment on function private.note_open is 'Los pasos 1 a 6 de la puerta, para lo anotado y para guardar su foto. Crea el renglón de private.note_inbox. Sin respuesta: puede seguir.';

create function private.note_do(p_kind text, p_data jsonb, p_said timestamptz, p_clock jsonb, p_phone_key uuid, p_bucket text, p_path text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  d constant jsonb := p_data;
  v_phone constant uuid := coalesce(p_phone_key, (d ->> 'p_phone_key')::uuid);
  v_out jsonb;
begin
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
  when 'evidence' then
    v_out := to_jsonb(public.record_location_evidence((d ->> 'p_id')::uuid, d ->> 'p_kind', (d ->> 'p_ref_id')::uuid, (d ->> 'p_site_id')::uuid, (d ->> 'p_lat')::float8, (d ->> 'p_lng')::float8,
      (d ->> 'p_accuracy_m')::real, (d ->> 'p_is_mocked')::boolean, p_said));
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
  when 'photo' then perform public.set_entry_photo((d ->> 'entry_id')::uuid, p_path);
  when 'gate_photo' then perform public.gate_set_entry_photo((d ->> 'entry_id')::uuid, p_path);
  when 'log_photo' then perform public.set_log_photo((d ->> 'p_log_id')::uuid, p_path);
  when 'verif_photo', 'cover_photo' then  -- su ruta ya quedó escrita con el inicio o la llegada: solo falta que el archivo esté
    if not exists (select 1 from storage.objects f where f.bucket_id = p_bucket and f.name = p_path) then
      raise exception 'la foto no ha llegado' using errcode = 'P0002';
    end if;
  when 'report' then
    v_out := public.photo_submit((d ->> 'p_task')::uuid, (d ->> 'p_lat')::float8, (d ->> 'p_lng')::float8, d ->> 'p_issue', p_said, (d ->> 'p_device_id')::uuid);
  when 'patrol_photo' then
    v_out := public.patrol_photo((d ->> 'p_id')::uuid, (d ->> 'p_point')::uuid, (d ->> 'p_lat')::float8, (d ->> 'p_lng')::float8, p_said, (d ->> 'p_device_id')::uuid, (d ->> 'p_accuracy_m')::real, (d ->> 'p_is_mocked')::boolean);
  when 'cover_arrive' then
    v_out := public.shift_cover_arrive((d ->> 'p_shift')::uuid, (d ->> 'p_lat')::float8, (d ->> 'p_lng')::float8, (d ->> 'p_accuracy_m')::real, (d ->> 'p_is_mocked')::boolean, coalesce(d ->> 'p_ticket', ''),
      nullif(d -> 'p_entry', 'null') || jsonb_build_object('at', p_said), p_clock);
  when 'cover_cant' then v_out := public.cover_cant_arrive((d ->> 'p_shift')::uuid, d ->> 'p_reason', d ->> 'p_note', p_said, p_clock);
  when 'cover_delay' then v_out := public.cover_delay((d ->> 'p_id')::uuid, (d ->> 'p_shift')::uuid, (d ->> 'p_eta')::timestamptz, d ->> 'p_note', p_said, p_clock);
  end case;
  return v_out;
end $$;
comment on function private.note_do is 'Llama a la función de siempre de cada clase de private.note_kinds. No decide nada.';

create function public.note_send(p_id uuid, p_kind text, p_data jsonb, p_said timestamptz, p_clock jsonb default null, p_key text default null, p_owner uuid default null) returns jsonb
language plpgsql security definer set search_path = '' set statement_timeout = '8s' set lock_timeout = '1s'
as $$
declare
  v_claims text := current_setting('request.jwt.claims', true);
  o record;
  t record;
  v_result jsonb;
  v_code text;
  v_msg text;
  v_answer text;
  v_site uuid := private.try_uuid(coalesce(p_data ->> 'p_site_id', p_data ->> '_site'));
  v_failed timestamptz;
  v_tell boolean := false;
begin
  select * into o from private.note_open(p_id, p_kind, p_data, p_said, p_clock, p_key, p_owner);
  if o.done or (o.note).id is null then
    return jsonb_strip_nulls(jsonb_build_object('answer', o.answer, 'reason', o.reason, 'wait_s', o.wait_s));
  end if;
  select k.* into t from private.note_kinds() k where k.kind = p_kind;
  v_answer := o.answer;
  v_msg := o.reason;

  -- 7. Entra como esa persona, solo para esta llamada: así valen las reglas y los disparadores de siempre.
  if p_key is not null then
    perform set_config('request.jwt.claims', json_build_object('sub', (o.note).person_id, 'role', 'authenticated')::text, true);
  end if;
  if v_answer is null then
    perform set_config('saas.note', p_id::text, true);
    begin
      v_result := private.note_do(p_kind, p_data, (o.note).said_at, (o.note).clock, o.phone_key, (o.note).photo_bucket, (o.note).photo_path);
    exception when others then
      get stacked diagnostics v_code = returned_sqlstate, v_msg = message_text;
      if private.note_verdict(t.grp, v_code) is null then raise; end if;
    end;
    perform set_config('saas.note', '', true);
    v_answer := private.note_verdict(t.grp, v_code, v_result);
    if v_code is null and t.grp = 'cubrir' then v_msg := v_result ->> 'message'; end if;
  end if;

  -- 8. La respuesta y los avisos de hoy, a nombre de su dueño.
  v_failed := case when v_answer = 'otra_vez' then coalesce((o.note).first_failed_at, now()) else (o.note).first_failed_at end;
  if coalesce(t.tells, false) then
    if v_answer = 'aplicada' and (o.note).told_failing then
      -- Los candados de lo que acaba de entrar siguen tomados. Si alguien tiene ese aviso, no se le espera: falla la llamada entera y el teléfono la
      -- repite. Así, si dos se cruzan, la que cede es siempre ésta y nunca el pánico ni quien atiende el aviso.
      perform 1 from public.alerts a where a.id = private.op_retry_alert(p_id) for no key update nowait;
      perform public.report_op_saved(p_id, now());
    elsif v_answer = 'no_aplicada' or (v_answer = 'otra_vez' and not (o.note).told_failing and now() >= v_failed + interval '10 minutes') then
      begin
        perform public.report_rejected_op(p_id, v_site, p_kind, p_data ->> '_label',
          case when v_answer = 'no_aplicada' then v_msg else 'el servidor no lo ha podido guardar; el teléfono lo sigue intentando' end, (o.note).said_at, v_answer = 'otra_vez');
        v_tell := v_answer = 'otra_vez';
      exception when insufficient_privilege or invalid_parameter_value then
        v_tell := v_answer = 'otra_vez';  -- ya no está en ese sitio: no hay a quién avisarle, como hoy
      end;
    end if;
  end if;
  if p_key is not null then perform set_config('request.jwt.claims', coalesce(v_claims, '{}'), true); end if;
  update private.note_inbox n
     set answer = v_answer, reason = left(v_msg, 500), tries = n.tries + 1, first_failed_at = v_failed, told_failing = n.told_failing or v_tell,
         body = case when v_answer in ('no_aplicada', 'por_revisar') and pg_column_size(p_data) <= 32768 then p_data - 'p_ticket' end
   where n.id = p_id;
  -- Con la llave no se lee nada: solo si entró y por qué.
  return jsonb_strip_nulls(jsonb_build_object('answer', v_answer, 'reason', v_msg)) || case when p_key is null and v_result is not null then jsonb_build_object('result', v_result) else '{}' end;
end $$;
comment on function public.note_send is 'La puerta de lo que el teléfono tenía guardado: una anotación por llamada, con la sesión o con la llave del cuaderno. Contesta aplicada, no_aplicada, por_revisar, espera u otra_vez.';

create function public.note_photo_open(p_id uuid, p_kind text, p_data jsonb, p_said timestamptz, p_clock jsonb default null, p_key text default null, p_owner uuid default null) returns jsonb
language plpgsql security definer set search_path = '' set statement_timeout = '8s' set lock_timeout = '1s'
as $$
declare o record;
begin
  select * into o from private.note_open(p_id, p_kind, p_data, p_said, p_clock, p_key, p_owner);
  if not o.done and (o.note).id is not null and (o.note).photo_path is null and coalesce(o.answer, 'por_revisar') = 'por_revisar' then
    raise exception 'esto no lleva foto' using errcode = '22023';  -- y no queda escrita
  end if;
  -- Lo que quedará por revisar también sube su foto.
  if not o.done and coalesce(o.answer, 'por_revisar') = 'por_revisar' then
    return jsonb_build_object('bucket', (o.note).photo_bucket, 'path', (o.note).photo_path);
  end if;
  return jsonb_strip_nulls(jsonb_build_object('answer', o.answer, 'reason', o.reason, 'wait_s', o.wait_s));
end $$;
comment on function public.note_photo_open is 'En qué archivo va la foto de una anotación, si se puede guardar. La llama la función de servidor note-photo antes de escribir el archivo.';

-- ───────────────────────── 7. La limpieza ─────────────────────────
create function private.note_cleanup() returns void
language sql security definer set search_path = ''
as $$
  update private.note_inbox set body = null where answer = 'no_aplicada' and body is not null and arrived_at < now() - interval '90 days';
  delete from private.note_inbox where answer = 'aplicada' and sure and arrived_at < now() - interval '90 days'
    and (photo_path is null or photo_deleted_at is not null or private.note_photo_used(photo_path));
  delete from private.note_keys where least(closed_at, issued_at + interval '30 days') < now() - interval '30 days';
$$;
comment on function private.note_cleanup is 'Una vez al día. Lo por revisar se queda hasta que alguien lo resuelva.';

CREATE OR REPLACE FUNCTION public.photo_cleanup_batch(p_limit integer DEFAULT 200)
 RETURNS TABLE(kind text, id uuid, bucket text, path text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  (select 'report', t.id, 'photo_reports', t.photo_path
   from public.photo_tasks t
   join public.sites s on s.id = t.site_id
   where t.photo_path is not null and t.photo_deleted_at is null and not t.keep
     and t.closed_at < now() - make_interval(days => s.photo_retention_days)
   order by t.closed_at
   limit p_limit)
  union all
  (select 'visitor_doc', e.id, 'visitor_docs', e.doc_photo_path
   from public.access_entries e
   join public.sites s on s.id = e.site_id
   where e.doc_photo_path is not null
     and coalesce(e.doc_photo_at, e.entered_at) < now() - make_interval(days => s.photo_retention_days)
   order by coalesce(e.doc_photo_at, e.entered_at)
   limit p_limit)
  union all
  (select 'patrol', x.id, 'patrol_photos', x.photo_path
   from public.patrol_scans x
   left join public.patrol_settings ps on ps.site_id = x.site_id
   where x.photo_path is not null and x.photo_deleted_at is null
     and x.created_at < now() - make_interval(days => coalesce(ps.photo_retention_days, 30))
   order by x.created_at
   limit p_limit)
  union all
  -- La que llegó por la puerta y ningún registro usa: no se aceptó, u otra persona ya había contestado ese pedido.
  (select 'note', n.id, n.photo_bucket, n.photo_path
   from private.note_inbox n
   where n.photo_path is not null and n.photo_deleted_at is null and n.answer in ('aplicada', 'no_aplicada') and n.arrived_at < now() - interval '90 days'
     and not exists (select 1 from private.note_inbox o where o.photo_path = n.photo_path and o.photo_bucket = n.photo_bucket and o.id <> n.id and coalesce(o.answer, 'espera') not in ('aplicada', 'no_aplicada'))
     and not private.note_photo_used(n.photo_path)
   order by n.arrived_at
   limit p_limit)
$function$;

drop function public.photo_cleanup_done(uuid[], uuid[], uuid[]);

CREATE OR REPLACE FUNCTION public.photo_cleanup_done(p_reports uuid[], p_entries uuid[], p_patrols uuid[] DEFAULT '{}'::uuid[], p_notes uuid[] DEFAULT '{}'::uuid[])
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_n int := 0;
  v_p int := 0;
  v_i int := 0;
  r record;
begin
  update public.photo_tasks set photo_deleted_at = now()
   where id = any (coalesce(p_reports, '{}')) and photo_deleted_at is null;
  get diagnostics v_n = row_count;
  for r in
    select e.company_id, count(*) as n from public.access_entries e
    where e.id = any (coalesce(p_entries, '{}')) and e.doc_photo_path is not null
    group by e.company_id
  loop
    insert into public.audit_log (company_id, actor, action, detail)
    values (r.company_id, null, 'visitor_photos_auto_deleted', r.n || ' fotos de documento (plazo vencido)');
  end loop;
  update public.access_entries set doc_photo_path = null, doc_photo_at = null
   where id = any (coalesce(p_entries, '{}')) and doc_photo_path is not null;
  -- Fotos de ronda: el escaneo y su ubicación se conservan (el historial no se borra); solo se marca la foto.
  update public.patrol_scans set photo_deleted_at = now()
   where id = any (coalesce(p_patrols, '{}')) and photo_path is not null and photo_deleted_at is null;
  get diagnostics v_p = row_count;
  update private.note_inbox set photo_deleted_at = now() where id = any (coalesce(p_notes, '{}')) and photo_deleted_at is null;
  get diagnostics v_i = row_count;
  return v_n + v_p + v_i;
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
  -- Por la puerta, el archivo de esa anotación; sin ella, el del pedido.
  v_path := coalesce((select n.photo_path from private.note_current() n), t.company_id::text || '/' || t.site_id::text || '/' || t.id::text || '.jpg');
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

-- barrera: quita líneas de private.can_view_photo_report: ya no arma la ruta con el id del pedido; compara con la foto escrita en el pedido, que puede llevar el id de su anotación.

CREATE OR REPLACE FUNCTION private.can_view_photo_report(p_name text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(
    private.is_admin_of(private.try_uuid((storage.foldername(p_name))[1]))
    or (private.user_role() = 'supervisor'
        and private.site_in(private.try_uuid((storage.foldername(p_name))[2]),
                            private.try_uuid((storage.foldername(p_name))[1]))
        and private.sees_site(private.try_uuid((storage.foldername(p_name))[2])))
    or exists (select 1 from public.photo_tasks t
                where t.site_id = private.try_uuid((storage.foldername(p_name))[2])
                  and t.kind = 'request' and t.requested_by = (select auth.uid())
                  and t.photo_path = p_name),
    false)
$function$;

-- ───────────────────────── 8. El aviso "Todavía no se guarda" ─────────────────────────
create function private.op_retry_alert(p_id uuid) returns uuid language sql stable set search_path = ''
as $$
  select a.id from public.alerts a
   where a.source = 'other' and a.source_id = private.op_retry_key(p_id) and a.guard_id = (select auth.uid()) and private.relief_case_open(a)
$$;
comment on function private.op_retry_alert is 'Única que dice cuál es el aviso abierto de "Todavía no se guarda" de esa anotación, y solo a su dueño. Nunca hay dos: lo impide alerts_source_uq.';

-- barrera: quita líneas de public.report_op_saved: cuál es ese aviso lo contesta private.op_retry_alert.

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
   where a.id = private.op_retry_alert(p_id);
  if not found then return false; end if;
  update public.alerts a
     set reviewed_at = now(), review_outcome = 'justified',
         review_note = 'Se guardó a las ' || private.hora(a.company_id, (select t.at from private.note_take('op_saved', p_id, v.site_id, p_saved_at) t)) || '. No se perdió.'
   where a.id = v.id and private.relief_case_open(a);
  return found;
end $function$;

-- barrera: quita líneas de public.report_rejected_op: cuál es ese aviso lo contesta private.op_retry_alert.

CREATE OR REPLACE FUNCTION public.report_rejected_op(p_id uuid, p_site_id uuid, p_kind text, p_label text, p_error text, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_retrying boolean DEFAULT false)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_retry boolean := coalesce(p_retrying, false);
  v_site public.sites%rowtype;
  v_alert uuid;
  v_title text;
  v_kind text;
  v_detail text;
begin
  if p_id is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select a.id into v_alert from public.alerts a
   where a.source = 'other' and (a.source_id = p_id or v_retry and a.source_id = private.op_retry_key(p_id));
  if v_alert is not null then
    return v_alert;
  end if;
  select s.* into v_site from public.sites s
    join public.guard_sites gs on gs.site_id = s.id
   where s.active and gs.guard_id = v_uid and gs.active and (p_site_id is null or s.id = p_site_id)
   order by (s.id = p_site_id) desc nulls last
   limit 1;
  if not found then
    raise exception 'guarda no asignado a este sitio' using errcode = '42501';
  end if;
  v_kind := case when v_retry then 'registro_reintentando' when coalesce(p_error, '') like '%teléfono no registrado%' then 'telefono_no_registrado'
                 else 'registro_no_guardado' end;
  v_title := left(case v_kind when 'registro_reintentando' then 'Todavía no se guarda: ' when 'telefono_no_registrado' then 'Teléfono no registrado: '
                       else 'No se guardó: ' end
                  || coalesce(nullif(btrim(p_label), ''), coalesce(p_kind, 'registro'))
                  || ' de ' || coalesce((select p.full_name from public.profiles p where p.id = v_uid), 'un guarda'), 120);
  v_detail := left(case when v_retry then 'El sistema falla al guardarlo desde hace más de 10 minutos. El teléfono lo sigue intentando; si entra, este aviso se cierra solo'
                        else 'El teléfono del guarda lo envió pero no quedó guardado. Motivo: ' || coalesce(nullif(btrim(p_error), ''), 'sin motivo') end
                   || coalesce('. Hora del teléfono: ' || private.hora(v_site.company_id, p_happened_at), '')
                   || '. Llame al guarda para confirmar qué pasó.', 500);
  if not v_retry then
    -- Se había avisado que se seguía intentando y nadie lo ha cerrado: el mismo aviso pasa a ser el rechazo.
    update public.alerts a set source_id = p_id
     where a.id = private.op_retry_alert(p_id) and private.relief_case_open(a)
    returning a.id into v_alert;
    if v_alert is not null then
      perform private.alert_fact(v_alert, v_kind, v_title, v_detail);
      return v_alert;
    end if;
  end if;
  select x.id into v_alert from private.alert_open(
    p_kind => v_kind, p_company_id => v_site.company_id, p_site_id => v_site.id, p_guard_id => v_uid, p_source => 'other',
    p_source_id => case when v_retry then private.op_retry_key(p_id) else p_id end, p_severity => 'orange', p_title => v_title,
    p_detail => v_detail) x;
  return v_alert;
end $function$;

revoke all on function private.op_retry_alert(uuid) from public, anon, authenticated;
revoke all on function private.note_key_owner(text, timestamptz, boolean, jsonb), private.note_verdict(text, text, jsonb), private.note_kinds(), private.note_said(text, uuid, timestamptz, timestamptz, boolean, boolean), private.note_turn(uuid), private.note_current(), private.note_photo_used(text),
  private.note_photo_path(uuid, text, jsonb, uuid, uuid), private.note_read(timestamptz, jsonb, timestamptz, timestamptz), private.note_key_close(text, uuid, uuid, uuid),
  private.note_open(uuid, text, jsonb, timestamptz, jsonb, text, uuid), private.note_do(text, jsonb, timestamptz, jsonb, uuid, text, text), private.note_cleanup(),
  public.note_key_issue(uuid, timestamptz, jsonb), public.note_send(uuid, text, jsonb, timestamptz, jsonb, text, uuid), public.note_photo_open(uuid, text, jsonb, timestamptz, jsonb, text, uuid),
  public.photo_cleanup_done(uuid[], uuid[], uuid[], uuid[]) from public, anon, authenticated;
grant execute on function public.note_key_issue(uuid, timestamptz, jsonb) to authenticated;
grant execute on function public.note_send(uuid, text, jsonb, timestamptz, jsonb, text, uuid), public.note_photo_open(uuid, text, jsonb, timestamptz, jsonb, text, uuid) to anon, authenticated;
grant execute on function public.photo_cleanup_done(uuid[], uuid[], uuid[], uuid[]) to service_role;

do $mig$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('note-cleanup', '37 9 * * *', 'select private.note_cleanup()');
  end if;
end $mig$;
