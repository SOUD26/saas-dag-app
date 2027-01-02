-- Pánico en dos olas (Isaac, 2026-11-27): primero el supervisor del sitio (y monitoreo, cuando exista);
-- si nadie toca "Atendiendo" en 2 minutos, suena a la administración. Si el sitio no tiene supervisor,
-- la administración recibe desde el primer segundo.
-- Además: teléfonos para el SMS de respaldo que manda el teléfono del guarda (sin internet, o si nadie atiende).

alter table public.panic_events add column if not exists escalated_at timestamptz;

-- Cada 30 s: pánicos sin atender de hace más de 2 min que aún no subieron a la administración.
create or replace function private.panic_admin_tick()
returns int
language plpgsql security definer set search_path = ''
as $$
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
          'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0'),
        body := jsonb_build_object('event_id', e.id, 'kind', 'escalate'),
        timeout_milliseconds := 5000);
      n := n + 1;
    exception when others then null;
    end;
  end loop;
  return n;
end $$;

-- Pánicos viejos sin atender no deben sonar a nadie más al activar esto
update public.panic_events set escalated_at = coalesce(attended_at, now()) where escalated_at is null;

select cron.schedule('panic-admin', '30 seconds', 'select private.panic_admin_tick()');
