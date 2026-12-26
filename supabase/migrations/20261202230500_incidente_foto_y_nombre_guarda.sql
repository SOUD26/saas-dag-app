-- Incidente con foto + nombre del guarda para monitoreo.
--  1) El guarda puede adjuntar UNA foto al incidente que reporta en la bitácora (desde el teléfono, con cola
--     sin señal). La foto va a un bucket privado y se ve en el caso (supervisor del sitio, administrador y
--     monitoreo de la empresa). El guarda la sube pero no la vuelve a ver.
--  2) Monitoreo lee solo el NOMBRE del guarda de una alerta de su empresa (no abre perfiles).
-- Las fotos de incidente NO se borran solas: el historial de casos no se limpia nunca (decisión de Isaac).

alter table public.site_log add column if not exists photo_path text;
alter table public.alerts add column if not exists photo_path text;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('incident_photos', 'incident_photos', false, 1048576, array['image/jpeg'])
on conflict (id) do nothing;

-- Ruta: <empresa>/<sitio>/<id de la anotación>.jpg. Solo el autor de la anotación (guarda asignado al sitio).
create or replace function private.can_upload_incident_photo(p_name text)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select l.author_id = (select auth.uid())
       and l.category = 'incidente'
       and private.user_role() = 'guard'
       and p_name = l.company_id::text || '/' || l.site_id::text || '/' || l.id::text || '.jpg'
       and exists (select 1 from public.guard_sites gs
                   where gs.site_id = l.site_id and gs.guard_id = (select auth.uid()) and gs.active)
    from public.site_log l
    where l.id = private.try_uuid(split_part(storage.filename(p_name), '.', 1))), false)
$$;

create or replace function private.can_view_incident_photo(p_name text)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(
    private.is_admin_of(private.try_uuid((storage.foldername(p_name))[1]))
    or (private.user_role() = 'supervisor'
        and private.site_in(private.try_uuid((storage.foldername(p_name))[2]),
                            private.try_uuid((storage.foldername(p_name))[1]))
        and private.sees_site(private.try_uuid((storage.foldername(p_name))[2])))
    or (private.monitor_company() is not null
        and private.monitor_company() = private.try_uuid((storage.foldername(p_name))[1])
        and private.site_in(private.try_uuid((storage.foldername(p_name))[2]),
                            private.try_uuid((storage.foldername(p_name))[1]))),
    false)
$$;
revoke execute on function private.can_upload_incident_photo(text) from public, anon;
revoke execute on function private.can_view_incident_photo(text) from public, anon;
grant execute on function private.can_upload_incident_photo(text) to authenticated;
grant execute on function private.can_view_incident_photo(text) to authenticated;

create policy "incident_photos: subir" on storage.objects for insert to authenticated
  with check (bucket_id = 'incident_photos' and private.can_upload_incident_photo(name));
-- Reintentos del teléfono (se cortó la señal a la mitad).
create policy "incident_photos: reemplazar" on storage.objects for update to authenticated
  using (bucket_id = 'incident_photos' and private.can_upload_incident_photo(name))
  with check (bucket_id = 'incident_photos' and private.can_upload_incident_photo(name));
create policy "incident_photos: ver" on storage.objects for select to authenticated
  using (bucket_id = 'incident_photos' and private.can_view_incident_photo(name));

-- El guarda anota dónde quedó la foto (después de subirla). Idempotente.
create or replace function public.set_log_photo(p_log_id uuid, p_path text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v public.site_log%rowtype;
begin
  select * into v from public.site_log where id = p_log_id for update;
  if not found then
    raise exception 'anotación no encontrada' using errcode = '22023';
  end if;
  if v.author_id is distinct from (select auth.uid()) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v.category <> 'incidente' then
    raise exception 'solo un incidente lleva foto' using errcode = '22023';
  end if;
  if p_path is distinct from (v.company_id::text || '/' || v.site_id::text || '/' || v.id::text || '.jpg') then
    raise exception 'ruta de foto inválida' using errcode = '22023';
  end if;
  if not exists (select 1 from storage.objects o where o.bucket_id = 'incident_photos' and o.name = p_path) then
    raise exception 'la foto no llegó' using errcode = '22023';
  end if;
  update public.site_log set photo_path = p_path where id = p_log_id;
  update public.alerts set photo_path = p_path where source = 'other' and source_id = p_log_id;
end $$;
revoke execute on function public.set_log_photo(uuid, text) from public, anon;
grant execute on function public.set_log_photo(uuid, text) to authenticated;

-- Nombre del guarda de una alerta: solo para quien ya puede ver esa alerta.
create or replace function public.alert_guard_name(p_alert uuid)
returns text
language sql stable security definer set search_path = '' as $$
  select p.full_name
    from public.alerts a
    join public.profiles p on p.id = a.guard_id
   where a.id = p_alert
     and (private.is_admin_of(a.company_id)
          or (a.site_id is not null and private.user_role() = 'supervisor' and private.sees_site(a.site_id))
          or (private.monitor_company() is not null and private.monitor_company() = a.company_id))
$$;
revoke execute on function public.alert_guard_name(uuid) from public, anon;
grant execute on function public.alert_guard_name(uuid) to authenticated;
