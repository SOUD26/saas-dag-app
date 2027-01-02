-- Plazo de conservación de fotos por sitio (Isaac, 2026-11-27): 6 meses para todas las fotos
-- (reportes de punto y documento del visitante), ajustable por el admin. Aditivo.
-- El guarda nunca borra: solo sube. El borrado lo hace el servidor (photo-cleanup, diario).

alter table public.sites
  add column if not exists photo_retention_days smallint not null default 180
  check (photo_retention_days between 7 and 365);

-- Solo el admin de la empresa (es política de datos, no operación del sitio).
create or replace function public.set_site_photo_retention(p_site uuid, p_days smallint)
returns smallint
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_company uuid;
begin
  select company_id into v_company from public.sites where id = p_site;
  if v_company is null or not private.is_admin_of(v_company) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_days is null or p_days < 7 or p_days > 365 then
    raise exception 'el plazo debe estar entre 7 y 365 días' using errcode = '22023';
  end if;
  update public.sites set photo_retention_days = p_days where id = p_site;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'photo_retention_set', p_site::text || ' · ' || p_days || ' días');
  return p_days;
end $$;

revoke execute on function public.set_site_photo_retention(uuid, smallint) from public, anon;
grant execute on function public.set_site_photo_retention(uuid, smallint) to authenticated;

-- Lo que toca borrar hoy (solo la llave de servicio: la usa la Edge Function).
create or replace function public.photo_cleanup_batch(p_limit integer default 200)
returns table (kind text, id uuid, bucket text, path text)
language sql stable security definer set search_path = '' as $$
  (select 'report', t.id, 'photo_reports', t.photo_path
   from public.photo_tasks t
   join public.sites s on s.id = t.site_id
   where t.photo_path is not null and t.photo_deleted_at is null and not t.keep
     and t.closed_at < now() - make_interval(days => s.photo_retention_days)
   order by t.closed_at
   limit p_limit)
  union all
  (select 'visitor_doc', e.id, 'visitor_docs', e.doc_photo_path
   from public.access_entries e
   join public.sites s on s.id = e.site_id
   where e.doc_photo_path is not null
     and coalesce(e.doc_photo_at, e.entered_at) < now() - make_interval(days => s.photo_retention_days)
   order by coalesce(e.doc_photo_at, e.entered_at)
   limit p_limit)
$$;

-- Marca como borrado lo que la Edge Function ya quitó del almacenamiento.
create or replace function public.photo_cleanup_done(p_reports uuid[], p_entries uuid[])
returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_n int := 0;
  r record;
begin
  update public.photo_tasks set photo_deleted_at = now()
   where id = any (coalesce(p_reports, '{}')) and photo_deleted_at is null;
  get diagnostics v_n = row_count;
  for r in
    select e.company_id, count(*) as n from public.access_entries e
    where e.id = any (coalesce(p_entries, '{}')) and e.doc_photo_path is not null
    group by e.company_id
  loop
    insert into public.audit_log (company_id, actor, action, detail)
    values (r.company_id, null, 'visitor_photos_auto_deleted', r.n || ' fotos de documento (plazo vencido)');
  end loop;
  update public.access_entries set doc_photo_path = null, doc_photo_at = null
   where id = any (coalesce(p_entries, '{}')) and doc_photo_path is not null;
  return v_n;
end $$;

revoke execute on function public.photo_cleanup_batch(integer), public.photo_cleanup_done(uuid[], uuid[])
  from public, anon, authenticated;
grant execute on function public.photo_cleanup_batch(integer), public.photo_cleanup_done(uuid[], uuid[])
  to service_role;

create or replace function private.photo_cleanup_tick()
returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  if exists (select 1 from public.photo_cleanup_batch(1)) then
    perform net.http_post(
      url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/functions/v1/photo-cleanup',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0'),
      body := '{}'::jsonb,
      timeout_milliseconds := 30000);
  end if;
end $$;
