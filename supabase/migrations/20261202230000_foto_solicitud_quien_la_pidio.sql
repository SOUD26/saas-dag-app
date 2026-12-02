-- Quién pidió la foto, guardado en la solicitud ("solicitud de María (supervisor)").
-- Así lo ven todos en la línea de tiempo aunque el supervisor no pueda leer el perfil del administrador.
alter table public.photo_tasks add column if not exists asker_label text;
update public.photo_tasks set asker_label = private.photo_asker(id) where kind = 'request' and asker_label is null;

create or replace function public.photo_request(p_site uuid, p_point uuid default null, p_place text default null,
                                                p_contact uuid default null, p_note text default null)
returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.photo_settings%rowtype;
  v_company uuid;
  v_guard uuid;
  v_today int;
  v_notify timestamptz := now();
  v_rest boolean := false;
  v_id uuid;
  v_point uuid := p_point;
  v_place text := left(nullif(btrim(coalesce(p_place, '')), ''), 80);
  v_limit int;
  v_minutes int;
  v_has boolean;
begin
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select company_id into v_company from public.sites where id = p_site and active;
  if v_company is null then
    raise exception 'sitio inválido' using errcode = '22023';
  end if;
  select * into s from public.photo_settings where site_id = p_site;
  v_has := found;
  if v_has then
    v_limit := s.requests_per_day; v_minutes := s.request_minutes;
  else
    v_limit := 3; v_minutes := 15;     -- valores por defecto de photo_settings
  end if;
  -- El límite diario protege al guarda de pedidos del cliente; administrador y supervisor no tienen tope.
  if p_contact is not null and v_limit = 0 then
    raise exception 'este sitio no acepta solicitudes del cliente (Reportes con foto > Ajustes)' using errcode = '22023';
  end if;
  if p_contact is not null and not exists (
       select 1 from public.site_contacts where id = p_contact and site_id = p_site and active) then
    raise exception 'ese contacto no está autorizado en este sitio' using errcode = '42501';
  end if;
  if v_point is not null then
    if not exists (select 1 from public.photo_points where id = v_point and site_id = p_site and (active or adhoc)) then
      raise exception 'punto inválido' using errcode = '22023';
    end if;
  else
    if v_place is null or length(v_place) < 2 then
      raise exception 'escribe el lugar a fotografiar (mínimo 2 letras)' using errcode = '22023';
    end if;
    select id into v_point from public.photo_points
     where site_id = p_site and adhoc and lower(name) = lower(v_place) limit 1;
    if v_point is null then
      insert into public.photo_points (company_id, site_id, name, active, adhoc, sort_order)
      values (v_company, p_site, v_place, false, true, 0) returning id into v_point;
    end if;
  end if;
  select count(*) into v_today from public.photo_tasks
   where site_id = p_site and kind = 'request'
     and (created_at at time zone private.photo_tz())::date = (now() at time zone private.photo_tz())::date;
  if p_contact is not null and v_today >= v_limit then
    raise exception 'se alcanzó el límite de % solicitudes por día en este sitio', v_limit using errcode = '22023';
  end if;
  select d.guard_id into v_guard from private.photo_duty(p_site) d;
  if v_guard is null then
    raise exception 'no hay guarda de turno en este sitio ahora; la solicitud no tendría a quién llegar' using errcode = '22023';
  end if;
  if v_has and private.photo_in_rest(s, now()) and not s.rest_wake_allowed then
    v_rest := true;
    v_notify := private.photo_rest_end(s, now());
  end if;
  insert into public.photo_tasks (company_id, site_id, point_id, kind, guard_id, notify_at, expires_at,
                                  in_rest, note, requested_by, requested_for)
  values (v_company, p_site, v_point, 'request', v_guard, v_notify,
          v_notify + make_interval(mins => v_minutes), v_rest,
          left(nullif(btrim(coalesce(p_note, '')), ''), 300), (select auth.uid()), p_contact)
  returning id into v_id;
  update public.photo_tasks set asker_label = private.photo_asker(v_id) where id = v_id;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'photo_requested',
          p_site::text || ' · ' || v_id::text || coalesce(' · ' || v_place, ''));
  return v_id;
end $$;
