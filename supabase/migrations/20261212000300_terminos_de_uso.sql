-- Términos de uso: todo usuario con empresa (administrador, supervisor, guarda, monitoreo, cliente, condómino) los acepta
-- en su primer ingreso, cada rol con el texto que le corresponde (el texto vive en la app). El súper admin no.
-- Queda guardado quién, con qué rol, cuándo y qué versión; si cambia la versión se vuelve a pedir.

create table if not exists public.terms_acceptances (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role public.app_role not null,
  version text not null,
  accepted_at timestamptz not null default now(),
  unique (user_id, version)
);
alter table public.terms_acceptances enable row level security;
drop policy if exists terms_acceptances_select on public.terms_acceptances;
create policy terms_acceptances_select on public.terms_acceptances for select to authenticated
  using (private.is_admin_of(company_id));
revoke all on public.terms_acceptances from anon;
revoke insert, update, delete, truncate, references, trigger on public.terms_acceptances from authenticated;

create or replace function private.terms_version() returns text
language sql immutable set search_path = '' as $$ select 'v1-2026-12'::text $$;
revoke all on function private.terms_version() from public, anon, authenticated;

-- {version, needed}: needed = tiene empresa, no es súper admin y aún no aceptó la versión vigente.
create or replace function public.my_terms_status() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'version', private.terms_version(),
    'needed', coalesce((select p.role <> 'super_admin' and p.company_id is not null and p.active
                          and not exists (select 1 from public.terms_acceptances a
                                           where a.user_id = p.id and a.version = private.terms_version())
                          from public.profiles p where p.id = (select auth.uid())), false))
$$;
revoke all on function public.my_terms_status() from public, anon;
grant execute on function public.my_terms_status() to authenticated;

create or replace function public.accept_terms(p_version text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  p public.profiles%rowtype;
begin
  select * into p from public.profiles where id = v_uid and active;
  if not found or p.role = 'super_admin' or p.company_id is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_version is distinct from private.terms_version() then
    raise exception 'Los términos cambiaron: vuelva a abrir la pantalla.' using errcode = '22023';
  end if;
  insert into public.terms_acceptances (company_id, user_id, role, version) values (p.company_id, v_uid, p.role, p_version)
  on conflict (user_id, version) do nothing;
  insert into public.audit_log (company_id, actor, action, detail) values (p.company_id, v_uid, 'terms_accepted', p.role || ' · ' || p_version);
end $$;
revoke all on function public.accept_terms(text) from public, anon;
grant execute on function public.accept_terms(text) to authenticated;
