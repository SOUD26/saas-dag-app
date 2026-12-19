-- Botón de pánico (aditivo: no toca nada existente salvo agregar una tabla y dos funciones).
-- Decisiones de Isaac (2026-11-27):
--   * Lo presionan el guarda, el supervisor y el administrador.
--   * Lo reciben el supervisor asignado al sitio y TODOS los administradores de la empresa, a la vez.
--   * El súper admin NO lo recibe: esta tabla no lo deja leerla (a propósito, aunque is_admin_of lo incluya).
--   * El primero que toca "Atendiendo" lo queda atendiendo; los demás lo ven atendido.
--   * Todo trae id creado en el teléfono: si la cola lo reenvía, no se duplica.
-- Además cada pánico entra a la bandeja de alertas como roja (source = 'panic') para el historial.

create table public.panic_events (
  id uuid primary key,
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  post_id uuid references public.site_posts(id) on delete set null,
  sender_id uuid not null references public.profiles(id) on delete restrict,
  sender_role public.app_role not null,
  sender_name text not null,
  sender_phone text,
  lat double precision check (lat is null or lat between -90 and 90),
  lng double precision check (lng is null or lng between -180 and 180),
  happened_at timestamptz not null,
  offline boolean not null default false,
  created_at timestamptz not null default now(),
  attended_by uuid references public.profiles(id) on delete set null,
  attended_name text,
  attended_at timestamptz,
  constraint panic_attended_ck check ((attended_at is null) = (attended_by is null))
);
create index panic_events_open_idx on public.panic_events (company_id, created_at desc) where attended_at is null;
create index panic_events_site_idx on public.panic_events (site_id, created_at desc);

alter table public.panic_events enable row level security;
-- Lo ven: quien lo envió, los administradores de SU empresa (no el súper admin) y los supervisores del sitio.
create policy panic_events_select on public.panic_events for select to authenticated
  using (
    sender_id = (select auth.uid())
    or (private.user_role() = 'company_admin' and company_id = private.user_company())
    or (private.user_role() = 'supervisor' and exists (
          select 1 from public.supervisor_sites ss
          where ss.site_id = panic_events.site_id and ss.supervisor_id = (select auth.uid())))
  );
revoke all on public.panic_events from anon;
revoke insert, update, delete, truncate, references, trigger on public.panic_events from authenticated;

-- ---------- Disparar ----------
create or replace function public.trigger_panic(
  p_id uuid, p_site_id uuid, p_post_id uuid default null,
  p_lat double precision default null, p_lng double precision default null,
  p_happened_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  v_site public.sites%rowtype;
  v_old public.panic_events%rowtype;
  v_prof public.profiles%rowtype;
begin
  if p_id is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  select * into v_old from public.panic_events where id = p_id;
  if found then
    if v_old.sender_id is distinct from v_uid then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    return p_id;
  end if;
  select * into v_site from public.sites where id = p_site_id and active;
  if not found or not coalesce(
       (v_role = 'guard' and exists (select 1 from public.guard_sites gs
                                     where gs.site_id = p_site_id and gs.guard_id = v_uid and gs.active))
       or (v_role = 'supervisor' and exists (select 1 from public.supervisor_sites ss
                                             where ss.site_id = p_site_id and ss.supervisor_id = v_uid))
       or (v_role = 'company_admin' and private.user_company() = v_site.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_post_id is not null and not exists (
       select 1 from public.site_posts p where p.id = p_post_id and p.site_id = p_site_id) then
    p_post_id := null;
  end if;
  select * into v_prof from public.profiles where id = v_uid;

  insert into public.panic_events (id, company_id, site_id, post_id, sender_id, sender_role, sender_name,
                                   sender_phone, lat, lng, happened_at, offline)
  values (p_id, v_site.company_id, p_site_id, p_post_id, v_uid, v_role, v_prof.full_name, v_prof.phone,
          p_lat, p_lng, private.device_time(p_happened_at), private.is_offline(p_happened_at));

  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
  values (v_site.company_id, p_site_id, p_post_id, case when v_role = 'guard' then v_uid end,
          'panic', p_id, 'red', 'PÁNICO',
          v_prof.full_name || ' presionó el botón de pánico en ' || v_site.name);

  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'panic_triggered', v_uid, p_id::text);
  return p_id;
end $$;

-- ---------- Atender (el primero gana) ----------
create or replace function public.attend_panic(p_id uuid)
returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  e public.panic_events%rowtype;
  v_name text;
  v_first boolean;
begin
  select * into e from public.panic_events where id = p_id for update;
  if not found or not coalesce(
       (v_role = 'company_admin' and private.user_company() = e.company_id)
       or (v_role = 'supervisor' and exists (select 1 from public.supervisor_sites ss
                                             where ss.site_id = e.site_id and ss.supervisor_id = v_uid)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if e.attended_at is not null then
    return e.attended_by = v_uid;
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  update public.panic_events
     set attended_by = v_uid, attended_name = v_name, attended_at = now()
   where id = p_id;
  v_first := true;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (e.company_id, v_uid, 'panic_attended', e.sender_id, p_id::text);
  return v_first;
end $$;

revoke execute on function public.trigger_panic(uuid, uuid, uuid, double precision, double precision, timestamptz) from public, anon;
revoke execute on function public.attend_panic(uuid) from public, anon;
grant execute on function public.trigger_panic(uuid, uuid, uuid, double precision, double precision, timestamptz) to authenticated;
grant execute on function public.attend_panic(uuid) to authenticated;

-- Avisos en vivo (Realtime respeta la política de arriba: cada quien recibe solo lo suyo).
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                     where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'panic_events') then
    alter publication supabase_realtime add table public.panic_events;
  end if;
end $$;
