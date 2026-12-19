-- Archivos sin dueño: la primera carpeta no es una empresa ni una persona que exista
-- (p. ej. al borrar los datos demo, 2026-11-28). Supabase no deja borrarlos desde SQL; los borra la
-- Edge Function `storage-orphans`. Solo service_role. Se despierta con private.storage_orphans_tick().
-- (Tarea diaria en pg_cron: pendiente, la bloqueó la revisión de seguridad de la sesión.)
create or replace function public.storage_orphans_batch(p_limit int default 500)
returns table (bucket text, path text)
language sql stable security definer set search_path = ''
as $$
  select o.bucket_id::text, o.name
    from storage.objects o
   where o.bucket_id in ('avatars', 'logos', 'documents', 'visitor_docs', 'photo_reports')
     and not exists (select 1 from public.companies c where c.id::text = split_part(o.name, '/', 1))
     and not exists (select 1 from public.profiles p where p.id::text = split_part(o.name, '/', 1))
     and o.created_at < now() - interval '1 hour'
   limit greatest(1, least(coalesce(p_limit, 500), 1000))
$$;
revoke all on function public.storage_orphans_batch(int) from public, anon, authenticated;
grant execute on function public.storage_orphans_batch(int) to service_role;

-- Despertador: igual que photo_cleanup_tick (misma autorización), otra función.
do $mig$
declare d text;
begin
  d := pg_get_functiondef('private.photo_cleanup_tick'::regproc);
  d := replace(d, 'private.photo_cleanup_tick()', 'private.storage_orphans_tick()');
  d := replace(d, 'public.photo_cleanup_batch(1)', 'public.storage_orphans_batch(1)');
  d := replace(d, '/functions/v1/photo-cleanup', '/functions/v1/storage-orphans');
  if position('storage-orphans' in d) = 0 or position('storage_orphans_batch' in d) = 0 then
    raise exception 'photo_cleanup_tick cambió: revisar a mano';
  end if;
  execute d;
end $mig$;
revoke all on function private.storage_orphans_tick() from public, anon, authenticated;
