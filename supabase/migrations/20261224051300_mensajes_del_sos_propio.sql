-- Lo que escribe en su caso quien pidió auxilio (PR 229; contrato de alertas v2 §6; docs/alertas-y-panico.md, S9 y S10).
-- El PR 229 deja escribir en un SOS sin guarda (supervisor o administrador en ruta). El servidor no estaba listo:
--   1. private.alert_first_response tomaba cualquier mensaje de un supervisor o administrador como "primera respuesta",
--      también el de quien pidió ayuda: el historial decía "Atendida por" esa misma persona, y ya no cambiaba.
--   2. Un mensaje solo avisaba al guarda de la alerta, y "sin leer" solo contaba mensajes de guardas. En un SOS sin
--      guarda nadie se enteraba de lo escrito, ni quien pidió auxilio de lo que le contestaban.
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
