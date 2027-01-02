-- Monitoreo ve la foto de los guardas activos de su empresa (Isaac, 2026-12-25), para reconocer a quién buscan en un pánico.
-- Diseño: docs/disenos/foto-del-guarda-para-monitoreo.md

-- Dueña de "quién puede ver la foto de esta persona". La usan la política "avatars: ver" y public.person_photos.
-- El módulo se pregunta aquí: private.monitor_company no lo mira, y apagarlo no termina las coberturas abiertas.
create or replace function private.can_view_person(p_profile uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select (t.id = (select auth.uid()) and private.user_role() is not null)
        or private.is_admin_of(t.company_id)
        or private.supervises_guard(t.id)
        or (private.user_role() = 'guard' and exists (
              select 1 from public.guard_sites me
              where me.guard_id = (select auth.uid()) and me.active
                and (exists (select 1 from public.supervisor_sites ss
                             where ss.site_id = me.site_id and ss.supervisor_id = t.id)
                     or exists (select 1 from public.guard_sites o
                                where o.site_id = me.site_id and o.guard_id = t.id and o.active))))
        or (t.role = 'guard' and t.active and t.company_id = private.monitor_company()
            and private.module_on(t.company_id, 'monitoreo'))
    from public.profiles t where t.id = p_profile), false)
$$;

-- Dónde está la foto de cada persona, para quien puede verla. No decide nada: le pregunta a la dueña.
-- Quien no tiene foto sale con la ruta vacía; de quien no se puede ver no sale nada, exista o no.
create or replace function public.person_photos(p_ids uuid[])
returns table (id uuid, avatar_path text)
language plpgsql stable security definer set search_path = '' as $$
begin
  if cardinality(p_ids) > 200 then
    raise exception 'Son demasiadas personas: pida las fotos de 200 en 200.' using errcode = '22023';
  end if;
  return query
    select p.id, p.avatar_path from public.profiles p
     where p.id = any (p_ids) and private.can_view_person(p.id);
end $$;
revoke all on function public.person_photos(uuid[]) from public, anon;
grant execute on function public.person_photos(uuid[]) to authenticated;
