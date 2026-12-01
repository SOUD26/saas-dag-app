-- Pánico sin atender 90 s → llamada automática (Twilio) al supervisor del sitio y a los administradores.
-- Se repite cada 3 minutos hasta que alguien toque "Atendiendo" (máximo 5 rondas, para limitar costo).
-- Aditivo. La llamada la hace la función `panic-escalate`; pg_cron la despierta cada 15 segundos.
create extension if not exists pg_cron;

alter table public.panic_events
  add column if not exists call_rounds int not null default 0,
  add column if not exists last_call_at timestamptz;

-- Bitácora de llamadas: a quién se llamó y cómo terminó. Sin el número completo (solo últimos 4).
create table if not exists public.panic_calls (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.panic_events(id) on delete cascade,
  company_id uuid not null references public.companies(id),
  user_id uuid not null references public.profiles(id),
  phone_last4 text,
  round int not null,
  ok boolean not null,
  detail text,
  created_at timestamptz not null default now()
);
alter table public.panic_calls enable row level security;
-- La ven los administradores de esa empresa (no el súper admin: igual que el pánico).
create policy panic_calls_admin_select on public.panic_calls for select to authenticated
  using (exists (select 1 from public.profiles p
                 where p.id = (select auth.uid()) and p.role = 'company_admin'
                   and p.company_id = panic_calls.company_id and p.active));
create index if not exists panic_calls_event_idx on public.panic_calls(event_id);

create or replace function private.panic_escalate_tick() returns void
language plpgsql security definer set search_path = '' as $$
begin
  -- Solo despierta a la función si hay algo pendiente (evita llamadas inútiles al servidor).
  if exists (select 1 from public.panic_events
             where attended_by is null and call_rounds < 5
               and created_at < now() - interval '90 seconds'
               and created_at > now() - interval '30 minutes'
               and (last_call_at is null or last_call_at < now() - interval '3 minutes')) then
    perform net.http_post(
      url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/functions/v1/panic-escalate',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0'),
      body := '{}'::jsonb,
      timeout_milliseconds := 10000);
  end if;
end $$;

select cron.unschedule('panic-escalate') where exists (select 1 from cron.job where jobname = 'panic-escalate');
select cron.schedule('panic-escalate', '15 seconds', 'select private.panic_escalate_tick()');
