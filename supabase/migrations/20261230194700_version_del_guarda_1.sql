-- La versión del guarda sobre una falta la lee solo quien la decide (regla base 36). Paso 1 de 2: cambia quién la lee y deja de copiarla.
-- Diseño: docs/disenos/version-del-guarda-en-la-conversacion.md. Si el paso 2 no entra, todo funciona: solo quedan sin vaciar las copias viejas.
-- barrera: quita líneas de private.fault_reply_recipients: quien registró la falta y quien puso la consecuencia; hoy las dos cosas las hace solo la administración
-- barrera: quita líneas de private.is_fault_reply_recipient: ya no busca en la lista de avisos; contesta quien decide la falta
-- barrera: quita líneas de public.case_consequence_answer: la copia de la versión en guard_comment; queda en el historial y en la conversación
-- barrera: quita líneas de public.guard_faults: guard_comment sale del historial de la consecuencia

-- ───────────────────────── 1. La dueña ─────────────────────────
create or replace function private.is_fault_reply_recipient(p_alert_id uuid) returns boolean language sql stable security definer set search_path to '' as $function$
  -- ¿Quien mira puede leer la versión del guarda de esta alerta? Quien puede decidir la falta, y nadie más. (Quien la escribió lee la suya: eso lo sabe la fila.)
  select exists (select 1 from public.alerts a where a.id = p_alert_id and private.fault_decides(a, 'fault'))
$function$;

create or replace function private.fault_reply_recipients(p_alert_id uuid) returns setof uuid language sql stable security definer set search_path to '' as $function$
  -- A quién le llega el aviso de que el guarda contestó una falta ya decidida: la administración, el tercer escalón de la escalera.
  select unnest(private.step_people(a.company_id, a.site_id, 3, null)) from public.alerts a where a.id = p_alert_id
$function$;

create function private.consequence_disagreement(p_alert_id uuid) returns text language sql stable security definer set search_path to '' as $function$
  -- Lo último que escribió quien pregunta al no aceptar la consecuencia de este caso.
  select e.note from public.case_consequence_events e
   where e.alert_id = p_alert_id and e.kind = 'disagreed' and e.actor_id = (select auth.uid())
   order by e.created_at desc, e.id limit 1
$function$;
revoke all on function private.consequence_disagreement(uuid) from public, anon, authenticated, service_role;

-- ───────────────────────── 2. Las tablas le preguntan ─────────────────────────
-- Solo por las filas que llevan la versión. Las demás se leen como antes, con sus preguntas hechas una vez por consulta.
-- Espera 2 segundos como mucho. Si una está ocupada se sueltan las dos y se reintenta, para que nada se quede formado detrás de la publicación.
-- El historial va primero, en el mismo orden en que escribe el guarda al contestar.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  for i in 1..10 loop
    begin
      perform set_config('lock_timeout', '2s', true);
      alter policy case_consequence_events_select on public.case_consequence_events using (
        case when kind = 'disagreed' then actor_id = (select auth.uid()) or private.is_fault_reply_recipient(alert_id)
        else
          guard_id = (select auth.uid())
          or (select private.user_role()) = 'super_admin'::public.app_role
          or company_id = (select private.my_admin_company())
          or ((select private.user_role()) = 'supervisor'::public.app_role and site_id is not null
              and site_id = any (((select private.my_sites()))::uuid[]))
        end);
      alter policy alert_messages_select on public.alert_messages using (
        case when kind = 'fault_reply' then author_id = (select auth.uid()) or private.is_fault_reply_recipient(alert_id)
        else
          (select private.user_role()) = 'super_admin'::public.app_role
          or company_id = (select private.my_admin_company())
          or site_id = any (((select private.my_supervised_sites()))::uuid[])
          or company_id = (select private.monitor_company())
          or exists (select 1 from public.alerts al
                      where al.id = alert_messages.alert_id and al.guard_id = (select auth.uid()))
          or (site_id is null and company_id = (select private.my_supervisor_company())
              and exists (select 1 from public.alerts al
                           where al.id = alert_messages.alert_id and al.source = 'panic' and al.site_id is null))
        end);
      exit;
    exception when lock_not_available then
      if i = 10 then
        raise exception 'La conversación o el historial de las consecuencias siguió ocupado después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
      end if;
      raise notice 'Tabla ocupada, intento % de 10', i;
    end;
    perform pg_sleep(3);
  end loop;
  perform set_config('lock_timeout', v_antes, true);
end $$;

-- ───────────────────────── 3. Lo que el guarda escribe ya no se copia en la consecuencia ─────────────────────────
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

  update public.case_consequences
     set state = case when p_action = 'sign' then 'signed' else 'disagreed' end,
         answered_at = now()
   where id = c.id;
  insert into public.case_consequence_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                              actor_role, consequence_kind, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, case when p_action = 'sign' then 'signed' else 'disagreed' end,
          v_uid, v_name, 'guard', c.kind, v_comment);
  if p_action = 'disagree' then
    insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (coalesce(p_id, gen_random_uuid()), a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'fault_reply',
            left('No estoy de acuerdo con la consecuencia: ' || v_comment, 600))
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

CREATE OR REPLACE FUNCTION public.guard_faults()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(t order by t ->> 'recorded_at' desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'alert_id', al.id,
      'case_no', al.case_no,
      'title', al.title,
      'site', (select s.name from public.sites s where s.id = al.site_id),
      'alert_at', al.created_at,
      'status', case when al.case_state = 'closed' and al.case_outcome = 'fault' then 'active'
                     when al.case_state = 'closed' then 'annulled' else 'review' end,
      'pending', u.pending,
      'fault_type', case when u.pending then al.suggested_fault else coalesce(al.fault_type,
                    (select e.fault_type from public.alert_case_events e
                      where e.alert_id = al.id and e.outcome = 'fault' order by e.created_at desc limit 1)) end,
      'note', case when al.case_state = 'closed' then al.case_note when u.pending then u.note end,
      'recorded_at', case when u.pending then u.at else (select min(e.created_at) from public.alert_case_events e
                       where e.alert_id = al.id and e.outcome = 'fault') end,
      -- De una por decidir no se le dice quién la reportó, solo su rol (regla base 36).
      'recorded_by', case when not u.pending then (select e.actor_name from public.alert_case_events e
                       where e.alert_id = al.id and e.outcome = 'fault' order by e.created_at limit 1) end,
      'recorded_role', case when u.pending then u.role else (select e.actor_role from public.alert_case_events e
                         where e.alert_id = al.id and e.outcome = 'fault' order by e.created_at limit 1) end,
      'reports', case when u.pending then coalesce((select jsonb_agg(jsonb_build_object('role', p.role, 'at', p.at, 'fault', p.fault, 'note', p.note) order by p.at, p.id)
                                                      from private.fault_reports(al) p), '[]'::jsonb) end,
      'replies_left', private.fault_replies_left(al.id, al.guard_id),
      'changed_at', al.changed_at,
      'changed_by', al.changed_name,
      'change_reason', al.change_reason,
      'consequence', (select jsonb_build_object(
                        'kind', c.kind, 'note', c.note, 'state', c.state,
                        'damage_description', c.damage_description, 'damage_amount', c.damage_amount,
                        'decided_name', c.decided_name, 'decided_role', c.decided_role, 'decided_at', c.decided_at,
                        'answered_at', c.answered_at,
                        -- Lo que él escribió al no aceptarla está en el historial de la consecuencia, y solo ahí.
                        'guard_comment', case when c.state = 'disagreed' then private.consequence_disagreement(al.id) end)
                        from public.case_consequences c where c.alert_id = al.id and c.state <> 'void'),
      'replies', coalesce((select jsonb_agg(jsonb_build_object('body', m.body, 'at', m.created_at) order by m.created_at)
                             from public.alert_messages m where m.alert_id = al.id and m.kind = 'fault_reply' and m.author_id = (select auth.uid())), '[]'::jsonb)
    ) as t
    from public.alerts al
    -- El primer reporte de una por decidir; si no lo hay, lo que anotó quien la dio por vista en otra pantalla (la app dice "Supervisión"), o el sistema.
    cross join lateral (
      select private.fault_undecided(al) as pending, coalesce(p.role, case when private.ended_by_person_at(al) is null then 'system' else 'staff' end) as role, coalesce(p.at, al.resolved_at, al.attend_since) as at,
             case when p.id is null then coalesce(al.resolved_note, al.attend_note) else p.note end as note
        from (select 1) x left join lateral (select * from private.fault_reports(al) f order by f.at, f.id limit 1) p on true) u
    where al.guard_id = (select auth.uid())
      and private.fault_hears(al) in ('pending', 'decided')
    order by al.created_at desc
    limit 200
  ) x
$function$;

-- ───────────────────────── 4. La alerta que cambió de guarda ─────────────────────────
CREATE OR REPLACE FUNCTION public.guard_alert_threads()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(t order by (t ->> 'unread')::boolean desc, t ->> 'last_at' desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'alert_id', al.id,
      'title', al.title,
      'case_no', al.case_no,
      'created_at', al.created_at,
      'site', (select s.name from public.sites s where s.id = al.site_id),
      'resolved_at', case when not u.pending then al.resolved_at end,
      -- Lo que le reportan lo ve en "Mis faltas" (public.guard_faults), sin el nombre de quien lo hizo; aquí, lo que se decidió.
      'resolved_name', case when not u.pending then case when al.closed_by is null then al.resolved_name else al.closed_name end end,
      'resolved_note', case when not u.pending then case when al.closed_by is null then al.resolved_note else al.case_note end end,
      'case_state', al.case_state,
      'case_outcome', case when al.case_state = 'closed' then al.case_outcome end,
      'fault_type', case when al.case_state = 'closed' then al.fault_type end,
      -- La versión sobre una falta la ve quien la escribió: si la alerta era de otro guarda, la de él no sale aquí (regla base 36).
      'last_at', (select max(m.created_at) from public.alert_messages m
                   where m.alert_id = al.id and m.author_role <> 'system' and m.kind <> 'reported'
                     and (m.kind <> 'fault_reply' or m.author_id = (select auth.uid()))),
      'unread', exists (select 1 from public.alert_messages m
                         where m.alert_id = al.id and m.author_role not in ('guard', 'system') and m.kind <> 'reported'
                           and m.created_at > coalesce(al.guard_read_at, '-infinity'::timestamptz)),
      'messages', (select jsonb_agg(jsonb_build_object('role', m.author_role, 'name', m.author_name,
                                                       'kind', m.kind, 'body', m.body, 'at', m.created_at)
                                    order by m.created_at)
                     from public.alert_messages m
                    where m.alert_id = al.id and m.author_role <> 'system' and m.kind <> 'reported'
                     and (m.kind <> 'fault_reply' or m.author_id = (select auth.uid())))
    ) as t
    from public.alerts al
    cross join lateral (select private.fault_undecided(al) as pending) u
    where al.guard_id = (select auth.uid())
      and al.created_at > now() - interval '7 days'
      and (al.resolved_at is null or al.resolved_at > now() - interval '7 days')
      and exists (select 1 from public.alert_messages m
                   where m.alert_id = al.id and m.author_role <> 'system' and m.kind <> 'reported'
                     and (m.kind <> 'fault_reply' or m.author_id = (select auth.uid())))
    order by al.created_at desc
    limit 20
  ) x
$function$;
