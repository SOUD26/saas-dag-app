-- Pánico atendido: cuando alguien toca "Atendiendo", se avisa a los demás teléfonos para que su alarma
-- (que suena sin parar) se calle sola. Aditivo: no cambia nada existente.
create or replace function private.panic_attended_push() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    perform net.http_post(
      url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/functions/v1/send-panic-push',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0'),
      body := jsonb_build_object('event_id', new.id, 'kind', 'attended'),
      timeout_milliseconds := 5000);
  exception when others then
    null; -- atender nunca falla por el aviso
  end;
  return null;
end $$;

create or replace trigger trg_panic_attended_push after update of attended_by on public.panic_events
  for each row when (old.attended_by is null and new.attended_by is not null)
  execute function private.panic_attended_push();
