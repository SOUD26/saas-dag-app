-- Todo "pendiente" debe tener una acción que lo cierre.
-- 1) Levantamiento de seguridad: la pregunta "direcciones" no estaba en la lista de claves que acepta
--    el servidor, así que nunca se guardaba y el levantamiento quedaba trabado en 15 de 16.
-- 2) Reportes con foto: "Marcar revisado" (con nota) para los que faltaron; el conteo de 24 h ya no cuenta
--    los revisados ni los de un sitio con reportes apagados.
-- 3) Guardas reincidentes: "Revisado / plan de acción" con nota y fecha.

-- 1) ---------------------------------------------------------------------------------------------
do $mig$
declare d text;
begin
  d := pg_get_functiondef('public.save_site_survey(uuid, jsonb)'::regprocedure);
  if position('''pnc'',''emergencias'',''horario''' in d) = 0 then
    raise exception 'save_site_survey cambió: revisar a mano';
  end if;
  d := replace(d, '''pnc'',''emergencias'',''horario''', '''pnc'',''emergencias'',''direcciones'',''horario''');
  execute d;
end $mig$;

-- 2) ---------------------------------------------------------------------------------------------
alter table public.photo_tasks
  add column if not exists reviewed_at timestamptz,
  add column if not exists reviewed_by uuid references public.profiles(id) on delete set null,
  add column if not exists review_note text check (review_note is null or length(review_note) <= 500);

do $mig$
declare d text;
begin
  d := pg_get_functiondef('public.supervisor_overview()'::regprocedure);
  if position('''missed'', count(*) filter (where t.status in (''expired'', ''cannot_leave'')))' in d) = 0 then
    raise exception 'supervisor_overview cambió: revisar a mano';
  end if;
  d := replace(d, '''missed'', count(*) filter (where t.status in (''expired'', ''cannot_leave'')))',
    '''missed'', count(*) filter (where t.status in (''expired'', ''cannot_leave'') and t.reviewed_at is null
                                  and coalesce((select ps.enabled from public.photo_settings ps where ps.site_id = s.id), false)),
                 ''enabled'', coalesce((select ps.enabled from public.photo_settings ps where ps.site_id = s.id), false))');
  execute d;
end $mig$;

create or replace function public.review_photo_misses(p_site uuid, p_note text default null)
returns integer
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_site public.sites%rowtype;
  v_n integer;
  v_name text;
  v_label text;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into v_site from public.sites where id = p_site;
  select full_name into v_name from public.profiles where id = v_uid;
  v_label := case when private.user_role()::text = 'supervisor' then 'Supervisor' else 'Administrador' end;
  update public.photo_tasks
     set reviewed_at = now(), reviewed_by = v_uid, review_note = left(coalesce(v_note, 'Revisado'), 500)
   where site_id = p_site and status in ('expired', 'cannot_leave') and reviewed_at is null;
  get diagnostics v_n = row_count;
  if v_n > 0 then
    insert into public.site_log (id, company_id, site_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), v_site.company_id, p_site, v_uid, v_name, v_label, 'novedad',
            left('Reportes con foto sin hacer: ' || v_n || ' revisados. ' || coalesce(v_note, 'Sin nota.'), 2000), now());
    insert into public.audit_log (company_id, actor, action, detail)
    values (v_site.company_id, v_uid, 'photo_misses_reviewed', v_site.name || ' · ' || v_n);
  end if;
  return v_n;
end $$;
revoke all on function public.review_photo_misses(uuid, text) from public, anon;
grant execute on function public.review_photo_misses(uuid, text) to authenticated;

-- 3) ---------------------------------------------------------------------------------------------
create table if not exists public.guard_repeat_reviews (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  guard_id uuid not null references public.profiles(id) on delete cascade,
  note text not null check (length(btrim(note)) between 3 and 1000),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz not null default now()
);
create index if not exists guard_repeat_reviews_guard_idx on public.guard_repeat_reviews (guard_id, reviewed_at desc);
alter table public.guard_repeat_reviews enable row level security;
drop policy if exists guard_repeat_reviews_select on public.guard_repeat_reviews;
create policy guard_repeat_reviews_select on public.guard_repeat_reviews for select to authenticated
  using (private.is_admin_of(company_id));
revoke all on public.guard_repeat_reviews from anon;
revoke insert, update, delete, truncate, references, trigger on public.guard_repeat_reviews from authenticated;

create or replace function public.review_repeat_guard(p_guard uuid, p_note text)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_company uuid;
  v_name text;
begin
  select company_id, full_name into v_company, v_name from public.profiles where id = p_guard and role = 'guard';
  if v_company is null or not coalesce(private.is_admin_of(v_company), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_note, ''))) < 3 then
    raise exception 'Escribe el plan de acción o la razón (mínimo 3 letras).' using errcode = '22023';
  end if;
  insert into public.guard_repeat_reviews (company_id, guard_id, note, reviewed_by)
  values (v_company, p_guard, left(btrim(p_note), 1000), v_uid);
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, v_uid, 'guard_repeat_reviewed', coalesce(v_name, p_guard::text) || ' · ' || left(btrim(p_note), 200));
end $$;
revoke all on function public.review_repeat_guard(uuid, text) from public, anon;
grant execute on function public.review_repeat_guard(uuid, text) to authenticated;
