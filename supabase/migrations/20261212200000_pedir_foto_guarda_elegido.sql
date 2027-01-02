-- Pedir foto a un guarda elegido (diseño "Diseños de Sitios", aprobado por Isaac 2026-12-12).
-- Antes: solo administrador y supervisor pedían, y la solicitud le llegaba al último guarda que recibió puesto.
-- Ahora:
--  * Pueden pedir: administrador, supervisor (sus sitios), monitoreo (sitios de su empresa) y la cuenta del
--    cliente (solo sus sitios). Cada solicitud queda a nombre de quien la pidió (requested_by).
--  * Se elige el guarda entre los que están de turno en el sitio (recibieron puesto y no está vencido), o
--    "Cualquiera del turno" (regla de siempre). Con guarda elegido, solo ese guarda la ve, la sube y la contesta.
--  * Tiempo para responder de 1 a 30 min: lo elige el personal (admin, supervisor, monitoreo). El cliente
--    usa el del sitio (Reportes con foto > Ajustes) y sigue con su tope de solicitudes por día.
--  * Quien pidió ve sus solicitudes y la foto que llegó (también el cliente, solo las suyas).
-- Aditivo e idempotente. No borra nada.

alter table public.photo_tasks add column if not exists guard_chosen boolean not null default false;

-- ---------- Quién puede pedir en este sitio: 'staff', 'client' o null ----------
create or replace function private.photo_requester_kind(p_site uuid)
returns text
language sql stable security definer set search_path = '' as $$
  select case
    when private.is_admin_of(s.company_id) then 'staff'
    when private.user_role() = 'supervisor' and private.sees_site(s.id) then 'staff'
    when s.company_id = private.monitor_company() then 'staff'
    when private.user_role() = 'client' and s.client_id is not null and s.client_id = private.user_client() then 'client'
  end
  from public.sites s
  where s.id = p_site and s.active and s.status = 'approved'
$$;
revoke all on function private.photo_requester_kind(uuid) from public, anon;
grant execute on function private.photo_requester_kind(uuid) to authenticated;

-- Guardas de turno en el sitio: recibieron puesto y la recepción no está vencida.
create or replace function private.photo_on_duty(p_site uuid)
returns table (guard_id uuid, post_name text, since timestamptz)
language sql stable security definer set search_path = '' as $$
  select distinct on (h.guard_id) h.guard_id, h.post_name, h.since
    from private.post_holders(p_site) h
   where not h.stale and h.guard_id is not null
   order by h.guard_id, h.since desc
$$;
revoke all on function private.photo_on_duty(uuid) from public, anon, authenticated;

-- ---------- Datos de la ventana "Pedir foto" ----------
-- Al cliente solo le llega nombre y puesto de los guardas de turno de SU sitio.
create or replace function public.photo_request_form(p_site uuid)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_kind text := private.photo_requester_kind(p_site);
  s public.photo_settings%rowtype;
  v_has boolean;
  v_minutes int;
  v_limit int;
  v_used int;
begin
  if v_kind is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into s from public.photo_settings where site_id = p_site;
  v_has := found;
  v_minutes := case when v_has then s.request_minutes else 15 end;
  v_limit := case when v_has then s.requests_per_day else 3 end;
  v_used := private.photo_client_requests_today(p_site);
  return jsonb_build_object(
    'site', (select name from public.sites where id = p_site),
    'kind', v_kind,
    'minutes', least(30, greatest(1, v_minutes)),
    'site_minutes', v_minutes,
    'client_limit', v_limit,
    'client_left', greatest(0, v_limit - v_used),
    'guards', coalesce((
      select jsonb_agg(jsonb_build_object('id', d.guard_id, 'name', p.full_name, 'post', d.post_name, 'ready', true)
                       order by d.post_name, p.full_name)
        from private.photo_on_duty(p_site) d
        join public.profiles p on p.id = d.guard_id), '[]'::jsonb)
      || coalesce((
      -- Con turno ahora pero todavía sin recibir puesto: se muestran sin poder elegirse ("sin llegar").
      select jsonb_agg(jsonb_build_object('id', x.guard_id, 'name', x.full_name, 'post', null, 'ready', false)
                       order by x.full_name)
        from (select distinct sh.guard_id, p.full_name
                from public.shifts sh
                join public.profiles p on p.id = sh.guard_id
               where sh.site_id = p_site and not coalesce(sh.cancelled, false)
                 and now() between sh.starts_at and sh.ends_at
                 and not exists (select 1 from private.photo_on_duty(p_site) d where d.guard_id = sh.guard_id)) x),
      '[]'::jsonb),
    'points', coalesce((
      select jsonb_agg(jsonb_build_object('id', pp.id, 'name', pp.name) order by pp.sort_order, pp.created_at)
        from public.photo_points pp
       where pp.site_id = p_site and pp.active and not pp.adhoc), '[]'::jsonb));
end $$;
revoke all on function public.photo_request_form(uuid) from public, anon;
grant execute on function public.photo_request_form(uuid) to authenticated;

-- Solicitudes de hoy que cuentan para el tope del cliente: las de la cuenta del cliente y las hechas
-- en nombre de un contacto del cliente. Las del personal no gastan el tope.
create or replace function private.photo_client_requests_today(p_site uuid)
returns integer
language sql stable security definer set search_path = '' as $$
  select count(*)::int from public.photo_tasks t
   where t.site_id = p_site and t.kind = 'request'
     and (t.created_at at time zone private.photo_tz())::date = (now() at time zone private.photo_tz())::date
     and (t.requested_for is not null
          or exists (select 1 from public.profiles p where p.id = t.requested_by and p.role = 'client'))
$$;
revoke all on function private.photo_client_requests_today(uuid) from public, anon, authenticated;

-- ---------- La solicitud ----------
-- p_guard: guarda elegido (null = cualquiera del turno). p_minutes: 1 a 30, solo personal.
drop function if exists public.photo_request(uuid, uuid, text, uuid, text);
create or replace function public.photo_request(p_site uuid, p_point uuid default null, p_place text default null,
                                                p_contact uuid default null, p_note text default null,
                                                p_guard uuid default null, p_minutes integer default null)
returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_kind text := private.photo_requester_kind(p_site);
  s public.photo_settings%rowtype;
  v_company uuid;
  v_guard uuid;
  v_notify timestamptz := now();
  v_rest boolean := false;
  v_id uuid;
  v_point uuid := p_point;
  v_place text := left(nullif(btrim(coalesce(p_place, '')), ''), 80);
  v_limit int;
  v_minutes int;
  v_has boolean;
  v_for_client boolean;
begin
  if v_kind is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_contact is not null and v_kind <> 'staff' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select company_id into v_company from public.sites where id = p_site;
  select * into s from public.photo_settings where site_id = p_site;
  v_has := found;
  if v_has then
    v_limit := s.requests_per_day; v_minutes := s.request_minutes;
  else
    v_limit := 3; v_minutes := 15;     -- valores por defecto de photo_settings
  end if;
  v_for_client := v_kind = 'client' or p_contact is not null;
  -- El tiempo lo elige el personal (1 a 30 min). El cliente usa el del sitio.
  if v_kind = 'staff' and p_minutes is not null then
    if p_minutes < 1 or p_minutes > 30 then
      raise exception 'el tiempo para responder va de 1 a 30 minutos' using errcode = '22023';
    end if;
    v_minutes := p_minutes;
  end if;
  -- El límite diario protege al guarda de pedidos del cliente; el personal no tiene tope.
  if v_for_client and v_limit = 0 then
    raise exception 'este sitio no acepta solicitudes del cliente (Reportes con foto > Ajustes)' using errcode = '22023';
  end if;
  if p_contact is not null and not exists (
       select 1 from public.site_contacts where id = p_contact and site_id = p_site and active) then
    raise exception 'ese contacto no está autorizado en este sitio' using errcode = '42501';
  end if;
  if v_for_client and private.photo_client_requests_today(p_site) >= v_limit then
    raise exception 'se alcanzó el límite de % solicitudes por día en este sitio', v_limit using errcode = '22023';
  end if;
  -- A quién le llega.
  if p_guard is not null then
    if not exists (select 1 from private.photo_on_duty(p_site) d where d.guard_id = p_guard) then
      raise exception 'ese guarda no está de turno en este sitio ahora' using errcode = '22023';
    end if;
    v_guard := p_guard;
  else
    select d.guard_id into v_guard from private.photo_duty(p_site) d;
    if v_guard is null then
      raise exception 'no hay guarda de turno en este sitio ahora; la solicitud no tendría a quién llegar' using errcode = '22023';
    end if;
  end if;
  -- Qué fotografiar: un punto del sitio o texto libre (crea un punto "suelto", fuera de las rondas).
  if v_point is not null then
    if not exists (select 1 from public.photo_points where id = v_point and site_id = p_site and (active or adhoc)) then
      raise exception 'punto inválido' using errcode = '22023';
    end if;
  else
    if v_place is null or length(v_place) < 2 then
      raise exception 'escribe qué debe fotografiar (mínimo 2 letras)' using errcode = '22023';
    end if;
    select id into v_point from public.photo_points
     where site_id = p_site and adhoc and lower(name) = lower(v_place) limit 1;
    if v_point is null then
      insert into public.photo_points (company_id, site_id, name, active, adhoc, sort_order)
      values (v_company, p_site, v_place, false, true, 0) returning id into v_point;
    end if;
  end if;
  if v_has and private.photo_in_rest(s, now()) and not s.rest_wake_allowed then
    v_rest := true;
    v_notify := private.photo_rest_end(s, now());
  end if;
  insert into public.photo_tasks (company_id, site_id, point_id, kind, guard_id, guard_chosen, notify_at, expires_at,
                                  in_rest, note, requested_by, requested_for)
  values (v_company, p_site, v_point, 'request', v_guard, p_guard is not null, v_notify,
          v_notify + make_interval(mins => v_minutes), v_rest,
          left(nullif(btrim(coalesce(p_note, '')), ''), 300), (select auth.uid()), p_contact)
  returning id into v_id;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'photo_requested',
          p_site::text || ' · ' || v_id::text || coalesce(' · ' || v_place, '') ||
          ' · guarda ' || case when p_guard is null then 'cualquiera del turno' else v_guard::text end ||
          ' · ' || v_minutes || ' min');
  return v_id;
end $$;
revoke execute on function public.photo_request(uuid, uuid, text, uuid, text, uuid, integer) from public, anon;
grant execute on function public.photo_request(uuid, uuid, text, uuid, text, uuid, integer) to authenticated;

-- ---------- Solo el guarda elegido la recibe, la ve, la sube y la contesta ----------
create or replace function private.photo_notify_one(p_task uuid)
returns void
language plpgsql volatile security definer set search_path = '' as $$
declare
  t record;
  v_guard uuid;
  v_mins int;
begin
  select pt.*, pp.name as point_name, pp.instructions, sc.full_name as contact_name
    into t
    from public.photo_tasks pt
    join public.photo_points pp on pp.id = pt.point_id
    left join public.site_contacts sc on sc.id = pt.requested_for
   where pt.id = p_task and pt.status = 'pending' and pt.notify_at <= now() and pt.notified_at is null
   for update of pt;
  if not found then return; end if;
  if t.guard_chosen then
    v_guard := t.guard_id;
  else
    select d.guard_id into v_guard from private.photo_duty(t.site_id) d;
    v_guard := coalesce(v_guard, t.guard_id);
  end if;
  v_mins := greatest(1, ceil(extract(epoch from t.expires_at - now()) / 60)::int);
  if t.kind = 'request' then
    perform private.push_enqueue(v_guard, t.company_id, 'photo_request', 'Piden foto: ' || t.point_name,
      coalesce(private.photo_asker_name(t.id), 'La central') || coalesce(': "' || t.note || '"', '') || ' · tiene ' || v_mins || ' min',
      'photo:' || t.id, jsonb_build_object('task_id', t.id, 'site_id', t.site_id), make_interval(mins => v_mins));
  else
    perform private.push_enqueue(v_guard, t.company_id, 'photo', 'Foto: ' || t.point_name,
      'Tiene ' || v_mins || ' min.' || coalesce(' ' || t.instructions, ''),
      'photo:' || t.id, jsonb_build_object('task_id', t.id, 'site_id', t.site_id), make_interval(mins => v_mins));
  end if;
  update public.photo_tasks set notified_at = now() where id = p_task;
end $$;

create or replace function private.photo_remind_due()
returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare
  t record;
  v_guard uuid;
  v_n int := 0;
  v_mins int;
begin
  for t in
    select pt.id, pt.site_id, pt.company_id, pt.guard_id, pt.guard_chosen, pt.expires_at, pt.kind, pp.name as point_name
      from public.photo_tasks pt join public.photo_points pp on pp.id = pt.point_id
     where pt.status = 'pending' and pt.notified_at is not null and pt.reminded_at is null
       and pt.expires_at > now() and pt.expires_at <= now() + interval '5 minutes'
       and pt.notified_at < now() - interval '2 minutes'
     for update of pt skip locked
  loop
    v_guard := null;
    if not t.guard_chosen then
      select d.guard_id into v_guard from private.photo_duty(t.site_id) d;
    end if;
    v_mins := greatest(1, ceil(extract(epoch from t.expires_at - now()) / 60)::int);
    perform private.push_enqueue(coalesce(v_guard, t.guard_id), t.company_id, case when t.kind = 'request' then 'photo_request' else 'photo' end,
      'Le quedan ' || v_mins || ' min: ' || t.point_name,
      'Todavía no ha enviado la foto. Si no puede salir, márquelo en la app.',
      'photo:' || t.id || ':remind', jsonb_build_object('task_id', t.id, 'site_id', t.site_id), make_interval(mins => v_mins));
    update public.photo_tasks set reminded_at = now() where id = t.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

create or replace function public.photo_guard_tasks(p_site uuid)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.photo_settings%rowtype;
  v_uid uuid := (select auth.uid());
begin
  if not private.photo_guard_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into s from public.photo_settings where site_id = p_site;
  if not found or not s.enabled then
    -- Las solicitudes del cliente pueden llegar aunque los avisos programados estén apagados.
    if not exists (select 1 from public.photo_tasks t where t.site_id = p_site and t.status = 'pending'
                     and (not t.guard_chosen or t.guard_id = v_uid)) then
      return jsonb_build_object('enabled', false, 'server_time', now(), 'tasks', '[]'::jsonb);
    end if;
  else
    perform private.photo_schedule(p_site);   -- respaldo si la tarea programada no corrió
  end if;
  return jsonb_build_object(
    'enabled', coalesce(s.enabled, false),
    'server_time', now(),
    'in_rest', case when s.site_id is null then false else private.photo_in_rest(s, now()) end,
    'postpones_left', case when s.site_id is null then 0 else private.photo_postpones_left(s) end,
    'postpone_minutes', coalesce(s.postpone_minutes, 10),
    'tasks', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', t.id, 'kind', t.kind, 'point_id', t.point_id, 'point', p.name,
        'instructions', p.instructions, 'note', t.note,
        'requested_by', private.photo_asker_name(t.id),
        'notify_at', t.notify_at, 'expires_at', t.expires_at,
        'postponed_count', t.postponed_count,
        'path', t.company_id::text || '/' || t.site_id::text || '/' || t.id::text || '.jpg')
        order by t.expires_at)
      from public.photo_tasks t
      join public.photo_points p on p.id = t.point_id
      where t.site_id = p_site and t.status = 'pending' and t.notify_at <= now()
        and (not t.guard_chosen or t.guard_id = v_uid)), '[]'::jsonb));
end $$;

create or replace function private.can_upload_photo_report(p_name text)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select private.user_role() = 'guard'
       and t.status = 'pending'
       and (not t.guard_chosen or t.guard_id = (select auth.uid()))
       and t.company_id = private.try_uuid((storage.foldername(p_name))[1])
       and t.site_id = private.try_uuid((storage.foldername(p_name))[2])
       and p_name = t.company_id::text || '/' || t.site_id::text || '/' || t.id::text || '.jpg'
       and exists (select 1 from public.guard_sites gs
                   where gs.site_id = t.site_id and gs.guard_id = (select auth.uid()) and gs.active)
    from public.photo_tasks t
    where t.id = private.try_uuid(split_part(storage.filename(p_name), '.', 1))), false)
$$;

-- Respaldo en la base: otro guarda no puede contestar (foto o "no puedo salir") una solicitud ajena.
create or replace function private.photo_chosen_guard_only() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.guard_chosen and old.status = 'pending' and new.status in ('done', 'cannot_leave')
     and (select auth.uid()) is not null and (select auth.uid()) is distinct from old.guard_id then
    raise exception 'esta foto se le pidió a otro guarda' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function private.photo_chosen_guard_only() from public, anon, authenticated;
drop trigger if exists trg_photo_chosen_guard_only on public.photo_tasks;
create trigger trg_photo_chosen_guard_only before update of status on public.photo_tasks
  for each row when (old.status is distinct from new.status)
  execute function private.photo_chosen_guard_only();

-- ---------- Quien pidió ve su foto (también el cliente y monitoreo, solo las suyas) ----------
create or replace function private.can_view_photo_report(p_name text)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(
    private.is_admin_of(private.try_uuid((storage.foldername(p_name))[1]))
    or (private.user_role() = 'supervisor'
        and private.site_in(private.try_uuid((storage.foldername(p_name))[2]),
                            private.try_uuid((storage.foldername(p_name))[1]))
        and private.sees_site(private.try_uuid((storage.foldername(p_name))[2])))
    or exists (select 1 from public.photo_tasks t
                where t.id = private.try_uuid(split_part(storage.filename(p_name), '.', 1))
                  and t.kind = 'request' and t.requested_by = (select auth.uid())
                  and p_name = t.company_id::text || '/' || t.site_id::text || '/' || t.id::text || '.jpg'),
    false)
$$;

-- Mis solicitudes en el sitio (últimos 30 días): lo que pedí, a quién, y qué pasó.
create or replace function public.my_photo_requests(p_site uuid)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if private.photo_requester_kind(p_site) is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', t.id, 'point', p.name, 'note', t.note, 'status', t.status,
             'guard', g.full_name, 'chosen', t.guard_chosen,
             'notify_at', t.notify_at, 'expires_at', t.expires_at, 'done_at', t.done_at,
             'response_note', t.response_note,
             'photo_path', case when t.photo_deleted_at is null then t.photo_path end)
           order by t.created_at desc)
      from (select * from public.photo_tasks
             where site_id = p_site and kind = 'request' and requested_by = (select auth.uid())
               and created_at > now() - interval '30 days'
             order by created_at desc limit 50) t
      join public.photo_points p on p.id = t.point_id
      left join public.profiles g on g.id = coalesce(t.done_by, t.guard_id)), '[]'::jsonb);
end $$;
revoke all on function public.my_photo_requests(uuid) from public, anon;
grant execute on function public.my_photo_requests(uuid) to authenticated;

-- "Quién la pidió" también nombra a monitoreo y a la cuenta del cliente.
create or replace function private.photo_asker(p_task uuid)
returns text
language sql stable security definer set search_path = '' as $$
  select 'solicitud de ' || coalesce(
           case when t.requested_for is not null then c.full_name || ' (cliente)' end,
           pr.full_name || ' (' || case pr.role when 'supervisor' then 'supervisor'
                                                 when 'monitoreo' then 'monitoreo'
                                                 when 'client' then 'cliente'
                                                 else 'administrador' end || ')',
           'la central')
  from public.photo_tasks t
  left join public.site_contacts c on c.id = t.requested_for
  left join public.profiles pr on pr.id = t.requested_by
  where t.id = p_task and t.kind = 'request'
$$;
