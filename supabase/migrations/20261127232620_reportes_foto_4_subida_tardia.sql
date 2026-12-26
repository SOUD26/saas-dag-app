-- Reportes con foto (4): una foto tomada sin señal puede llegar cuando el cron ya venció el aviso.
-- Se deja subir hasta 24 h después de vencido; photo_submit decide si llegó a tiempo (hora del teléfono).
create or replace function private.can_upload_photo_report(p_name text)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select private.user_role() = 'guard'
       and (t.status = 'pending' or (t.status = 'expired' and t.closed_at > now() - interval '24 hours'))
       and t.company_id = private.try_uuid((storage.foldername(p_name))[1])
       and t.site_id = private.try_uuid((storage.foldername(p_name))[2])
       and p_name = t.company_id::text || '/' || t.site_id::text || '/' || t.id::text || '.jpg'
       and exists (select 1 from public.guard_sites gs
                   where gs.site_id = t.site_id and gs.guard_id = (select auth.uid()) and gs.active)
    from public.photo_tasks t
    where t.id = private.try_uuid(split_part(storage.filename(p_name), '.', 1))), false)
$$;
