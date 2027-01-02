-- La versión del guarda sobre una falta (desacuerdo con la consecuencia o su versión escrita) — Isaac, 2026-12-18.
--
-- Causa raíz: public.alert_unread() contaba los mensajes 'fault_reply' de CUALQUIER caso (también cerrados) para
-- todo el personal que ve el sitio, sin límite de tiempo, y con el título original de la alerta. Así un desacuerdo
-- escrito a la 1 AM sobre el caso #3 (un pánico del 5/12, cerrado) salía al supervisor en rojo como
-- "PÁNICO · 3 mensajes nuevos", contando además un mensaje del 15/12 (la app solo filtraba 24 h por conversación).
--
-- Corrección (en SQL, no en la pantalla):
-- 1. private.fault_reply_recipients(alerta): quien puede decidir sobre la falta = administradores de la empresa
--    + quien registró la falta + quien decidió la consecuencia. Solo ellos reciben el aviso push y lo ven como nuevo.
--    (Monitoreo y los demás supervisores ya no.)
-- 2. alert_unread(): cuenta solo mensajes de las últimas 24 h (regla por MENSAJE, no por conversación), y marca
--    `dispute` cuando lo nuevo es solo la versión del guarda: la pantalla la muestra como "Versión del guarda ·
--    caso #N", no como la alerta original (no es una emergencia).
-- No toca pánico, escalera ni el estado de las alertas.

create or replace function private.fault_reply_recipients(p_alert_id uuid)
returns setof uuid
language sql stable security definer set search_path = ''
as $$
  select p.id
    from public.alerts a
    join public.profiles p on p.company_id = a.company_id and p.active
   where a.id = p_alert_id
     and (p.role = 'company_admin'
          or p.id in (select e.actor_id from public.alert_case_events e
                       where e.alert_id = a.id and e.outcome = 'fault' and e.actor_id is not null)
          or p.id in (select c.decided_by from public.case_consequences c
                       where c.alert_id = a.id and c.state <> 'void' and c.decided_by is not null))
$$;
revoke all on function private.fault_reply_recipients(uuid) from public, anon, authenticated;

-- ¿La persona que pregunta es de quienes deciden sobre esa falta? (sin exponer la lista)
create or replace function private.is_fault_reply_recipient(p_alert_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from private.fault_reply_recipients(p_alert_id) r where r = (select auth.uid()))
$$;
revoke all on function private.is_fault_reply_recipient(uuid) from public, anon;
grant execute on function private.is_fault_reply_recipient(uuid) to authenticated;

-- Cambia la forma del resultado (columna `dispute`): hay que borrarla y crearla de nuevo.
drop function if exists public.alert_unread();
create function public.alert_unread()
returns table (alert_id uuid, site_id uuid, site_name text, title text, unread int,
               last_at timestamptz, last_name text, last_body text, dispute boolean)
language sql stable security invoker set search_path = ''
as $$
  select m.alert_id, al.site_id, s.name,
         case when bool_and(m.kind = 'fault_reply')
              then 'Versión del guarda · caso #' || coalesce(al.case_no::text, '?')
              else al.title end,
         count(*)::int, max(m.created_at),
         (array_agg(m.author_name order by m.created_at desc))[1],
         (array_agg(m.body order by m.created_at desc))[1],
         bool_and(m.kind = 'fault_reply')
    from public.alert_messages m
    join public.alerts al on al.id = m.alert_id
    left join public.sites s on s.id = al.site_id
    left join public.alert_staff_reads r on r.alert_id = m.alert_id and r.user_id = (select auth.uid())
   where m.author_role = 'guard'
     and m.created_at > now() - interval '24 hours'
     and m.created_at > coalesce(r.read_at, '-infinity'::timestamptz)
     and case when m.kind = 'fault_reply' then private.is_fault_reply_recipient(al.id)
              else al.resolved_at is null and al.case_state <> 'closed' end
   group by m.alert_id, al.site_id, s.name, al.title, al.case_no
   order by max(m.created_at) desc
$$;
revoke all on function public.alert_unread() from public, anon;
grant execute on function public.alert_unread() to authenticated;

-- Avisos push de la versión del guarda: solo a quien decide sobre la falta (antes: admin + todo el sitio).
create or replace function public.fault_reply(p_alert_id uuid, p_body text, p_id uuid default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_body text := left(private.norm_text(p_body), 600);
  v_msg uuid := coalesce(p_id, gen_random_uuid());
  v_n int;
  v_site text;
  u uuid;
begin
  if v_body is null or length(v_body) < 3 then
    raise exception 'escribe tu versión' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or a.guard_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if not exists (select 1 from public.alert_case_events e where e.alert_id = a.id and e.outcome = 'fault') then
    raise exception 'este caso no tiene una falta registrada' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (v_msg, a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'fault_reply', v_body)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then return; end if;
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
end $$;
revoke all on function public.fault_reply(uuid, text, uuid) from public, anon;
grant execute on function public.fault_reply(uuid, text, uuid) to authenticated;

create or replace function public.case_consequence_answer(p_alert_id uuid, p_action text, p_comment text default null,
                                                          p_id uuid default null)
returns void
language plpgsql security definer set search_path = ''
as $$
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
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or a.guard_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into c from public.case_consequences where alert_id = a.id for update;
  if not found or c.state in ('void', 'no_action') then
    raise exception 'esta consecuencia ya no está vigente' using errcode = '22023';
  end if;
  -- Idempotente (la cola del teléfono puede repetir el envío).
  if (p_action = 'sign' and c.state = 'signed')
     or (p_action = 'disagree' and c.state = 'disagreed' and c.guard_comment is not distinct from v_comment) then
    return;
  end if;
  if c.state = 'signed' then
    raise exception 'ya firmaste esta consecuencia' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;

  update public.case_consequences
     set state = case when p_action = 'sign' then 'signed' else 'disagreed' end,
         guard_comment = case when p_action = 'disagree' then v_comment end,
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
        coalesce(v_site || ' · ', '') || 'Caso #' || coalesce(a.case_no::text, '') || ' · ' || coalesce(v_name, ''),
        'case_consequence_answer:' || c.id::text || ':' || p_action || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '24 hours');
    end loop;
  exception when others then
    raise warning 'case_consequence_answer push: %', sqlerrm;
  end;
end $$;
revoke all on function public.case_consequence_answer(uuid, text, text, uuid) from public, anon;
grant execute on function public.case_consequence_answer(uuid, text, text, uuid) to authenticated;
