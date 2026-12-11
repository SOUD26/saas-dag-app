-- Términos de uso: la empresa (su administrador) acepta que es responsable de sus permisos y licencias.
-- Se acepta en el primer ingreso de cada administrador de empresa (y de nuevo si cambia la versión).
-- Queda guardado quién, cuándo y qué versión. El texto vive en la app; aquí solo la versión vigente.

create table if not exists public.terms_acceptances (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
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

-- {version, needed}: needed = es administrador de empresa y aún no aceptó la versión vigente.
create or replace function public.my_terms_status() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'version', private.terms_version(),
    'needed', private.user_role() = 'company_admin'
              and not exists (select 1 from public.terms_acceptances a
                               where a.user_id = (select auth.uid()) and a.version = private.terms_version()))
$$;
revoke all on function public.my_terms_status() from public, anon;
grant execute on function public.my_terms_status() to authenticated;

create or replace function public.accept_terms(p_version text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_co uuid := private.user_company();
begin
  if private.user_role() is distinct from 'company_admin' or v_co is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_version is distinct from private.terms_version() then
    raise exception 'Los términos cambiaron: vuelva a abrir la pantalla.' using errcode = '22023';
  end if;
  insert into public.terms_acceptances (company_id, user_id, version) values (v_co, v_uid, p_version)
  on conflict (user_id, version) do nothing;
  insert into public.audit_log (company_id, actor, action, detail) values (v_co, v_uid, 'terms_accepted', p_version);
end $$;
revoke all on function public.accept_terms(text) from public, anon;
grant execute on function public.accept_terms(text) to authenticated;
