-- Candado de los avisos push (2026-12-05).
-- Problema: las funciones de servidor send-panic-push y send-push solo pedían la llave pública (anon), que está en la app
-- y en este repo. Quien la tuviera, y conociera el id de un pánico real, podía adelantar, repetir o gastar el aviso.
-- Arreglo: cada llamada legítima nace en la base (disparadores y tareas programadas) y lleva un "boleto" de un solo uso,
-- atado a esa función, ese evento y ese tipo, que vence a los 5 minutos. La función de servidor lo canjea en la base
-- (solo con la llave de servicio) antes de enviar nada; sin boleto válido responde 401.
-- No hay ningún secreto nuevo que guardar ni que rotar. La app nunca llama a estas funciones, así que no cambia nada ahí.
-- ORDEN: esta migración primero (los boletos empiezan a viajar; las funciones viejas los ignoran) y DESPUÉS se publican
-- las funciones nuevas. Al revés, el pánico dejaría de avisar.
create table if not exists private.push_tickets (
  token uuid primary key default gen_random_uuid(),
  fn text not null,
  event_id uuid,
  kind text not null,
  created_at timestamptz not null default now()
);
create index if not exists push_tickets_created_idx on private.push_tickets (created_at);
revoke all on private.push_tickets from public, anon, authenticated;

-- Emite un boleto (lo llaman solo los disparadores y tareas de abajo, que son de la base).
create or replace function private.push_ticket(p_fn text, p_event uuid, p_kind text) returns text
language plpgsql volatile security definer set search_path = '' as $$
declare v_token uuid;
begin
  delete from private.push_tickets where created_at < now() - interval '30 minutes';
  insert into private.push_tickets (fn, event_id, kind) values (p_fn, p_event, p_kind) returning token into v_token;
  return v_token::text;
end $$;
revoke all on function private.push_ticket(text, uuid, text) from public, anon, authenticated;

-- Canjea un boleto: verdadero una sola vez, solo si coincide función, evento y tipo, y no venció. Solo la llave de servicio.
create or replace function public.push_ticket_use(p_token uuid, p_fn text, p_event uuid, p_kind text) returns boolean
language plpgsql volatile security definer set search_path = '' as $$
declare n int;
begin
  delete from private.push_tickets
   where token = p_token and fn = p_fn and kind = p_kind and event_id is not distinct from p_event
     and created_at > now() - interval '5 minutes';
  get diagnostics n = row_count;
  return n = 1;
end $$;
revoke all on function public.push_ticket_use(uuid, text, uuid, text) from public, anon, authenticated;
grant execute on function public.push_ticket_use(uuid, text, uuid, text) to service_role;

-- Los cinco que llaman a las funciones de servidor ahora llevan su boleto en la cabecera x-push-ticket
-- (la llave pública sigue en Authorization: la puerta de Supabase la exige; lo que decide es el boleto).
CREATE OR REPLACE FUNCTION private.panic_push()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  begin
    perform net.http_post(
      url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/functions/v1/send-panic-push',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0',
          'x-push-ticket', private.push_ticket('send-panic-push', new.id, 'panic')),
      body := jsonb_build_object('event_id', new.id),
      timeout_milliseconds := 5000);
  exception when others then
    null; -- el pánico queda guardado aunque el aviso falle
  end;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION private.panic_attended_push()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  begin
    perform net.http_post(
      url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/functions/v1/send-panic-push',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0',
          'x-push-ticket', private.push_ticket('send-panic-push', new.id, 'attended')),
      body := jsonb_build_object('event_id', new.id, 'kind', 'attended'),
      timeout_milliseconds := 5000);
  exception when others then
    null; -- atender nunca falla por el aviso
  end;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION private.panic_admin_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  e record;
  n int := 0;
begin
  for e in
    select id from public.panic_events
     where attended_at is null and escalated_at is null
       and coalesce(happened_at, created_at) < now() - interval '2 minutes'
       and created_at > now() - interval '2 hours'
  loop
    begin
      perform net.http_post(
        url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/functions/v1/send-panic-push',
        headers := jsonb_build_object(
          'Content-Type', 'application/json',
          'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0',
          'x-push-ticket', private.push_ticket('send-panic-push', e.id, 'escalate')),
        body := jsonb_build_object('event_id', e.id, 'kind', 'escalate'),
        timeout_milliseconds := 5000);
      n := n + 1;
    exception when others then null;
    end;
  end loop;
  return n;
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
    select pe.id, pe.company_id, pe.site_id, pe.post_id, pe.attended_name, pe.help_eta
      from public.panic_events pe
     where pe.attended_at is not null and pe.help_arrived_at is null and pe.help_eta <= now()
       and pe.created_at > now() - interval '12 hours'
     for update skip locked
  loop
    v_hm := to_char(e.help_eta at time zone private.photo_tz(), 'HH24:MI');
    update public.panic_events
       set attended_by = null, attended_name = null, attended_at = null, help_eta = null,
           escalated_at = null, reopen_count = reopen_count + 1
     where id = e.id;
    update public.alerts a
       set severity = 'red', attend_state = 'tarde', attend_orig_sev = null,
           case_state = 'escalated', escalated_at = coalesce(a.escalated_at, now()),
           escalated_name = coalesce(a.escalated_name, 'Sistema'), escalated_auto = coalesce(a.escalated_auto, true)
     where a.source = 'panic' and a.source_id = e.id and a.resolved_at is null and a.case_state <> 'closed';
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'escalated',
           'El pánico vuelve a sonar: ' || coalesce(e.attended_name, 'quien atendía') || ' dijo que llegaba a las '
           || v_hm || ' y nadie marcó "Llegué al sitio".'
      from public.alerts a where a.source = 'panic' and a.source_id = e.id;
    insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
    select a.company_id, a.id, a.site_id, a.guard_id, 'auto_escalated', 'Sistema', 'system',
           'El pánico volvió a sonar: la ayuda no marcó llegada a las ' || v_hm || '.'
      from public.alerts a where a.source = 'panic' and a.source_id = e.id;
    if e.site_id is not null then
      insert into public.site_log (id, company_id, site_id, post_id, author_name, author_label, category, body, happened_at)
      values (gen_random_uuid(), e.company_id, e.site_id, e.post_id, 'Sistema', 'Sistema', 'panico',
              'El pánico vuelve a sonar: la ayuda no marcó llegada a las ' || v_hm, now());
    end if;
    begin
      perform net.http_post(
        url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/functions/v1/send-panic-push',
        headers := jsonb_build_object(
          'Content-Type', 'application/json',
          'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0',
          'x-push-ticket', private.push_ticket('send-panic-push', e.id, 'escalate')),
        body := jsonb_build_object('event_id', e.id, 'kind', 'escalate'),
        timeout_milliseconds := 5000);
    exception when others then null;
    end;
    n := n + 1;
  end loop;
  return n;
end $function$;

CREATE OR REPLACE FUNCTION private.push_call(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform net.http_post(
    url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/functions/v1/send-push',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0',
          'x-push-ticket', private.push_ticket('send-push', p_id, case when p_id is null then 'flush' else 'one' end)),
    body := case when p_id is null then '{}'::jsonb else jsonb_build_object('id', p_id) end,
    timeout_milliseconds := 8000);
exception when others then
  null;  -- el aviso queda en la cola y se reintenta
end $function$;
