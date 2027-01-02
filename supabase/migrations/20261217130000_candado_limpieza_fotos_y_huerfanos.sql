-- Candado de las funciones de limpieza (2026-12-17, lista de seguridad S3).
-- photo-cleanup y storage-orphans solo pedían la llave pública (anon). Ahora, igual que send-push y send-panic-push,
-- la llamada de la base lleva un "boleto" de un solo uso (x-push-ticket) y la función lo canjea con la llave de servicio.
-- Sin boleto válido responde 401. ORDEN: esta migración primero (los boletos empiezan a viajar; las funciones viejas
-- los ignoran) y DESPUÉS se publican las funciones nuevas (lo hace el CI en ese orden). No cambia nada visible en la app.
create or replace function private.photo_cleanup_tick()
returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  if exists (select 1 from public.photo_cleanup_batch(1)) then
    perform net.http_post(
      url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/functions/v1/photo-cleanup',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0',
        'x-push-ticket', private.push_ticket('photo-cleanup', null, 'tick')),
      body := '{}'::jsonb,
      timeout_milliseconds := 30000);
  end if;
end $$;
revoke all on function private.photo_cleanup_tick() from public, anon, authenticated;

create or replace function private.storage_orphans_tick()
returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  if exists (select 1 from public.storage_orphans_batch(1)) then
    perform net.http_post(
      url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/functions/v1/storage-orphans',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0',
        'x-push-ticket', private.push_ticket('storage-orphans', null, 'tick')),
      body := '{}'::jsonb,
      timeout_milliseconds := 30000);
  end if;
end $$;
revoke all on function private.storage_orphans_tick() from public, anon, authenticated;
