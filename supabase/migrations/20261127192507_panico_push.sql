-- Pánico: notificación al teléfono con la app cerrada (aditivo).
-- * device_tokens: la "dirección" de cada teléfono para las notificaciones (Firebase Cloud Messaging).
-- * Un disparador llama a la función de servidor `send-panic-push` cuando entra un pánico. Si falla o la
--   función no está configurada, el pánico se guarda igual (nunca se bloquea).
-- * La función de servidor reparte solo al supervisor del sitio y a los administradores de la empresa.

create extension if not exists pg_net with schema extensions;

alter table public.panic_events add column if not exists push_sent_at timestamptz;

create table public.device_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  company_id uuid references public.companies(id) on delete cascade,
  token text not null unique,
  platform text not null default 'android' check (platform in ('android', 'ios', 'web')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index device_tokens_user_idx on public.device_tokens (user_id);

alter table public.device_tokens enable row level security;
create policy device_tokens_select on public.device_tokens for select to authenticated
  using (user_id = (select auth.uid()));
revoke all on public.device_tokens from anon;
revoke insert, update, delete, truncate, references, trigger on public.device_tokens from authenticated;

-- El teléfono se registra al iniciar sesión. Si el mismo teléfono cambia de usuario, el token pasa al nuevo.
create or replace function public.register_device_token(p_token text, p_platform text default 'android')
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_company uuid := private.user_company();
  v_token text := nullif(btrim(coalesce(p_token, '')), '');
begin
  if v_uid is null or private.user_role() is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_token is null or length(v_token) > 4096 then
    raise exception 'token inválido' using errcode = '22023';
  end if;
  if p_platform is null or p_platform not in ('android', 'ios', 'web') then
    raise exception 'plataforma inválida' using errcode = '22023';
  end if;
  update public.device_tokens
     set user_id = v_uid, company_id = v_company, platform = p_platform, updated_at = now()
   where token = v_token;
  if not found then
    insert into public.device_tokens (user_id, company_id, token, platform)
    values (v_uid, v_company, v_token, p_platform);
  end if;
end $$;

-- Al cerrar sesión el teléfono deja de recibir lo de ese usuario.
create or replace function public.unregister_device_token(p_token text)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.device_tokens
   where token = p_token and user_id = (select auth.uid());
end $$;

revoke execute on function public.register_device_token(text, text) from public, anon;
revoke execute on function public.unregister_device_token(text) from public, anon;
grant execute on function public.register_device_token(text, text) to authenticated;
grant execute on function public.unregister_device_token(text) to authenticated;

-- Disparador: avisa a la función de servidor. La llave que lleva es la pública (anon), la misma de la app;
-- la función solo envía por un pánico que exista y una sola vez.
create or replace function private.panic_push() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    perform net.http_post(
      url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/functions/v1/send-panic-push',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0'),
      body := jsonb_build_object('event_id', new.id),
      timeout_milliseconds := 5000);
  exception when others then
    null; -- el pánico queda guardado aunque el aviso falle
  end;
  return null;
end $$;

create trigger trg_panic_push after insert on public.panic_events
  for each row execute function private.panic_push();
