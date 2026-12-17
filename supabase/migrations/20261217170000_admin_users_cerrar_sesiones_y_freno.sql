-- Seguridad S9 (2026-12-17): admin-users.
--  1) Al resetear la clave de alguien se cierran TODAS sus sesiones abiertas (antes la sesión vieja seguía viva).
--     Cierra las sesiones y con ellas sus llaves de renovación; el acceso ya emitido vence solo (≤ 1 h).
--  2) Freno de uso: máx. 20 acciones por administrador cada 10 min (crear usuario / resetear clave).
-- Solo service_role (lo que usa la función de borde); nada de esto es visible a la app.
create table if not exists private.admin_action_attempts (
  id     bigint generated always as identity primary key,
  caller uuid not null,
  at     timestamptz not null default now()
);
create index if not exists admin_action_attempts_idx on private.admin_action_attempts (caller, at desc);
alter table private.admin_action_attempts enable row level security;
revoke all on private.admin_action_attempts from public, anon, authenticated;

create or replace function public.admin_action_attempt(p_caller uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtext('admin-action:' || p_caller::text));
  if (select count(*) from private.admin_action_attempts where caller = p_caller and at > now() - interval '10 minutes') >= 20 then
    return false;
  end if;
  insert into private.admin_action_attempts (caller) values (p_caller);
  if random() < 0.02 then
    delete from private.admin_action_attempts where at < now() - interval '1 day';
  end if;
  return true;
end $$;
revoke execute on function public.admin_action_attempt(uuid) from public, anon, authenticated;
grant execute on function public.admin_action_attempt(uuid) to service_role;

create or replace function public.revoke_user_sessions(p_user uuid) returns integer
language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  delete from auth.sessions where user_id = p_user;   -- borra también sus refresh_tokens (cascada)
  get diagnostics n = row_count;
  return n;
end $$;
revoke execute on function public.revoke_user_sessions(uuid) from public, anon, authenticated;
grant execute on function public.revoke_user_sessions(uuid) to service_role;
