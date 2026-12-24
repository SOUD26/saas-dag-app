-- Lo que escribe en su caso quien pidió auxilio (PR 229; contrato de alertas v2 §6; docs/alertas-y-panico.md, S9 y S10).
-- El PR 229 deja escribir en un SOS sin guarda (supervisor o administrador en ruta). El servidor no estaba listo:
--   1. private.alert_first_response tomaba cualquier mensaje de un supervisor o administrador como "primera respuesta",
--      también el de quien pidió ayuda: el historial decía "Atendida por" esa misma persona, y ya no cambiaba.
--   2. Un mensaje solo avisaba al guarda de la alerta, y "sin leer" solo contaba mensajes de guardas. En un SOS sin
--      guarda nadie se enteraba de lo escrito, ni quien pidió auxilio de lo que le contestaban.
--   3. Un mensaje igual al último de la alerta se perdía sin decirlo ("Ayuda" dos veces, o contestar con las mismas
--      palabras), y la caja se vaciaba como si se hubiera enviado. Al guarda tampoco le avisaba el repetido.
-- En la base real no hay ningún caso con el dato mal (revisado el 24 dic, solo lectura): no se corrige nada de antes.

-- Dueña de "¿este aviso es el pánico que envió esta persona?" (sin excepción del administrador único: aunque pueda cerrar
-- su caso, sigue sin ser su propia ayuda).
create or replace function private.panic_sent_by(p_alert uuid, p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.alerts al join public.panic_events e on e.id = al.source_id
                  where al.id = p_alert and al.source = 'panic' and private.panic_is_own(e.sender_id, p_user))
$$;
revoke all on function private.panic_sent_by(uuid, uuid) from public, anon, authenticated;

create or replace function private.alert_first_response() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.author_role in ('supervisor', 'admin', 'monitor', 'staff')
     and not private.panic_sent_by(new.alert_id, new.author_id) then
    update public.alerts
       set first_response_at = new.created_at, first_response_by = new.author_id,
           first_response_name = new.author_name, first_response_role = new.author_role
     where id = new.alert_id and first_response_at is null;
  end if;
  return null;
end $$;

-- Dueña de "¿a quién le llega lo que alguien escribe en un SOS sin guarda?". Lo de quien pidió auxilio, a los mismos que
-- recibieron el SOS; lo de los demás, a quien pidió auxilio. La usan el aviso y "sin leer", para que nunca digan cosas
-- distintas. El pánico de un guarda no pasa por aquí: su conversación ya avisa (alert_reply, alert_respond).
create or replace function private.panic_message_to(m public.alert_messages) returns setof uuid
language sql stable security definer set search_path = '' as $$
  with c as (
    select e.id, e.sender_id, private.panic_is_own(e.sender_id, m.author_id) as own
      from public.alerts al join public.panic_events e on e.id = al.source_id
     where al.id = m.alert_id and al.source = 'panic' and al.guard_id is null
       -- lo que escribe una persona (alert_respond), no las notas del sistema
       and m.author_id is not null and m.kind in ('text', 'ack', 'calling', 'help', 'on_way'))
  select a.user_id from c cross join lateral private.panic_audience(c.id, 'first', 'cadena') a where c.own
  union
  select c.sender_id from c where not c.own
$$;
revoke all on function private.panic_message_to(public.alert_messages) from public, anon, authenticated;

-- "¿Este mensaje es para quien pregunta?" (para alert_unread, que corre con los permisos de quien mira).
create or replace function private.panic_message_mine(m public.alert_messages) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.panic_message_to(m) u where u = (select auth.uid()))
$$;
revoke all on function private.panic_message_mine(public.alert_messages) from public, anon;
grant execute on function private.panic_message_mine(public.alert_messages) to authenticated;

-- Aviso normal, sin sirena: el mismo tipo ('alert') que ya usa la respuesta de un guarda.
create or replace function private.panic_message_notify() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  u uuid;
begin
  select * into a from public.alerts where id = new.alert_id;
  if a.source is distinct from 'panic' then return null; end if;
  for u in select * from private.panic_message_to(new) loop
    perform private.push_enqueue(u, a.company_id, 'alert',
      '💬 ' || coalesce(new.author_name, 'Alguien') || ' (' || private.alert_role_label(new.author_role) || '): ' || left(new.body, 80),
      coalesce((select s.name from public.sites s where s.id = a.site_id), 'En ruta') || ' · ' || a.title,
      'panic_msg:' || new.id::text || ':' || u::text,
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '6 hours');
  end loop;
  return null;
end $$;
revoke all on function private.panic_message_notify() from public, anon, authenticated;
drop trigger if exists trg_panic_message_notify on public.alert_messages;
create trigger trg_panic_message_notify after insert on public.alert_messages
  for each row execute function private.panic_message_notify();

-- "Sin leer": además de lo que escribe un guarda, lo que se escribe en un SOS sin guarda, para quien le llega.
create or replace function public.alert_unread()
returns table (alert_id uuid, site_id uuid, site_name text, title text, unread int,
               last_at timestamptz, last_name text, last_body text, dispute boolean)
language sql stable security invoker set search_path = ''
as $$
  select m.alert_id, al.site_id, s.name,
         case when bool_and(m.kind = 'fault_reply')
              then 'Versión del guarda · caso #' || coalesce(al.case_no::text, '?')
              else al.title || coalesce(' · ' || private.alert_post_name(al.id), '') end,
         count(*)::int, max(m.created_at),
         (array_agg(m.author_name order by m.created_at desc))[1],
         (array_agg(m.body order by m.created_at desc))[1],
         bool_and(m.kind = 'fault_reply')
    from public.alert_messages m
    join public.alerts al on al.id = m.alert_id
    left join public.sites s on s.id = al.site_id
    left join public.alert_staff_reads r on r.alert_id = m.alert_id and r.user_id = (select auth.uid())
   where (m.author_role = 'guard' or (al.source = 'panic' and private.panic_message_mine(m)))
     and m.created_at > now() - interval '24 hours'
     and m.created_at > coalesce(r.read_at, '-infinity'::timestamptz)
     and case when m.kind = 'fault_reply' then private.is_fault_reply_recipient(al.id)
              else al.resolved_at is null and al.case_state <> 'closed' end
   group by m.alert_id, al.id, al.site_id, s.name, al.title, al.case_no
   order by max(m.created_at) desc
$$;

-- Lo que una persona escribe se guarda y avisa siempre, aunque repita lo último (S10). El doble toque lo frena la pantalla,
-- que apaga el botón mientras envía. Lo demás de la función queda igual.
-- barrera: quita líneas de public.alert_respond: la salida por "misma respuesta" deja de aplicar a los mensajes escritos, y el aviso de un mensaje al guarda se distingue por mensaje y no por su texto.
CREATE OR REPLACE FUNCTION public.alert_respond(p_alert_id uuid, p_kind text, p_note text DEFAULT NULL::text, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone)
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
  v_label text;
  v_cover int;
  v_esc int;
  v_mins int;
  v_state text;
  v_deadline timestamptz;
  v_hm text;
  v_text text;
  v_msg uuid;
begin
  if p_kind not in ('ack', 'calling', 'help', 'on_way', 'text') then
    raise exception 'respuesta inválida' using errcode = '22023';
  end if;
  if p_kind = 'text' and v_note is null then
    raise exception 'escribe la respuesta' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or not coalesce(
       private.is_admin_of(a.company_id)
       or private.supervisor_sees_alert(a)
       or private.monitor_company() = a.company_id, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- Un botón rápido repetido no dice nada nuevo; un mensaje escrito sí, aunque diga lo mismo ("Ayuda", "Ayuda").
  if p_kind not in ('on_way', 'text') and a.response_kind = p_kind and a.response_note is not distinct from v_note then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_label := case p_kind when 'on_way' then 'Voy en camino' when 'calling' then 'Lo llamo ahora'
                         when 'help' then 'Envío apoyo' when 'text' then 'Mensaje' else 'Entendido' end;
  update public.alerts
     set response_kind = p_kind, response_by = v_uid, response_name = v_name,
         response_note = v_note, response_at = now()
   where id = a.id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, p_kind, coalesce(v_note, v_label))
  returning id into v_msg;
  -- quien responde ya leyó la conversación
  insert into public.alert_staff_reads (alert_id, user_id, read_at) values (a.id, v_uid, now())
  on conflict (alert_id, user_id) do update set read_at = now();
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
            left(a.title || ' · ' || coalesce(v_note, v_label), 2000), now());
  end if;
  -- Al guarda solo si la alerta es suya (la reportó él o escribió en ella); un mensaje escrito le llega siempre.
  if a.guard_id is not null and a.guard_id <> v_uid and (p_kind = 'text' or private.guard_in_alert(a)) then
    perform private.push_enqueue(
      a.guard_id, a.company_id, 'alert_response',
      v_who || ': ' || case when p_kind = 'text' then left(v_note, 80) else v_label end,
      coalesce(v_name || ' · ', '') || a.title || case when p_kind <> 'text' then coalesce(' · ' || v_note, '') else '' end,
      'alert_resp:' || a.id::text || ':' || p_kind || ':' || case when p_kind = 'text' then v_msg::text else md5(coalesce(v_note, '')) end,
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id),
      interval '6 hours');
  end if;

  -- ---- Segundo reloj: la respuesta NO apaga el seguimiento ----
  if p_kind <> 'text' and private.attend_applies(a)
     and (a.severity in ('red', 'orange') or a.attend_state is not null) then
    select c.cover_arrival_minutes, c.alert_escalation_minutes into v_cover, v_esc
      from public.companies c where c.id = a.company_id;
    v_hm := null;
    if p_kind = 'on_way' and p_eta is not null
       and (p_eta < now() - interval '1 minute' or p_eta > now() + make_interval(mins => v_cover)) then
      raise exception 'La hora estimada de llegada debe ser dentro de los próximos % minutos.', v_cover using errcode = '22023';
    end if;
    if a.attend_state = 'en_sitio' and p_kind <> 'on_way' then
      -- Ya está en el sitio: un "Entendido" más no cambia nada, el reloj de resolución sigue.
      return;
    end if;
    if p_kind = 'on_way' and v_role <> 'monitor' and private.attend_needs_presence(a) then
      v_state := 'en_camino';
      v_deadline := coalesce(p_eta, now() + make_interval(mins => v_cover));
      v_hm := private.hora(a.company_id, v_deadline);
      v_text := coalesce(v_name, 'Alguien') || ' va en camino · llega a las ' || v_hm
                || '. Si no marca "Llegué al sitio" a esa hora, la alerta vuelve a rojo y sube al administrador.';
    else
      v_state := 'tomada';
      v_mins := case when coalesce(a.attend_orig_sev, a.severity) = 'red' then greatest(5, ceil(v_esc / 2.0)::int) else v_esc end;
      v_deadline := now() + make_interval(mins => v_mins);
      v_hm := private.hora(a.company_id, v_deadline);
      v_text := coalesce(v_name, 'Alguien') || ' la tomó (' || v_label || '). Debe resolverse antes de las ' || v_hm
                || ' o vuelve a rojo y sube al administrador.';
    end if;
    update public.alerts
       set attend_orig_sev = coalesce(attend_orig_sev, a.severity), severity = 'yellow', attend_state = v_state, attend_by = v_uid, attend_name = v_name,
           attend_eta = v_deadline, attend_since = now(), attend_arrived_at = null
     where id = a.id;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_text);
  end if;
end $function$;
