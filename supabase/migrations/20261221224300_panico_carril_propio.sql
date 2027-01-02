-- PR 4 del plan de arreglos: el pánico con carril propio (2026-12-21).
-- Causa (C2 de la auditoría): el pánico del guarda salía por la misma cola que todo lo demás, dependía de tener
-- sitio elegido en el teléfono y de la sesión; el SMS de respaldo solo conocía supervisores y administración.
-- Aquí, lado servidor:
--   1. private.panic_site_for: UNA regla para "a qué sitio va un pánico" (el elegido si es suyo; si no, el del
--      puesto que tiene, el de su turno, o cualquiera de sus sitios). El pánico ya no se rechaza por el sitio.
--   2. private.panic_sms_chain: UNA regla para "a quién va el SMS de respaldo": la misma cadena que suena con
--      panic_audience(..., 'reopen'): supervisores del sitio, monitoreo, compañeros (si lo manda un guarda) y
--      administración. Nunca quien lo envía.
--   3. public.panic_lane: el carril propio del teléfono (servicio de Android). Entra con la llave del teléfono,
--      sin sesión; solo marca "sin sesión" si el teléfono lo dice. public.panic_lane_state: el teléfono pregunta
--      con la llave si ya lo atendieron (para el SMS de los 2 min y la pantalla).
--   4. public.panic_lane_info: con sesión, el guarda guarda en el teléfono su sitio y su cadena de SMS para
--      cuando no haya señal.
--   5. private.panic_create no falla si el mismo pánico llega dos veces a la vez (H-09): devuelve el existente.
-- Orden de publicación: solo migración (no hay función de servidor nueva). El APK nuevo llama panic_lane; un APK
-- viejo sigue con trigger_panic / trigger_panic_ticket, que se quedan con la misma firma.

-- ---------- Por dónde entró el pánico ----------
alter table public.panic_events add column if not exists via text not null default 'sesion';
do $$ begin
  alter table public.panic_events add constraint panic_events_via_check check (via in ('sesion', 'llave'));
exception when duplicate_object then null; end $$;
comment on column public.panic_events.via is
  'sesion = trigger_panic con la sesión de la app; llave = carril propio del teléfono o pánico sin sesión (llave de pánico).';

-- ---------- Con qué rol lo atiende quien lo atiende ----------
-- Supervisor y administración tocan "VOY EN CAMINO"; monitoreo toca "ATENDIENDO" y atiende a distancia. La pantalla
-- no puede decir "va en camino" sin saberlo, y no todos los roles pueden leer el perfil de quien atiende.
-- Lo pone la base (nadie más escribe esta columna) cada vez que cambia attended_by, sea por atender o por reabrir.
alter table public.panic_events add column if not exists attended_role public.app_role;
comment on column public.panic_events.attended_role is
  'Rol de attended_by al atender (lo pone trg_panic_attended_role). monitoreo = atiende a distancia, nadie va por eso.';

create or replace function private.panic_attended_role() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.attended_role := (select p.role from public.profiles p where p.id = new.attended_by);
  return new;
end $$;
revoke all on function private.panic_attended_role() from public, anon, authenticated;
drop trigger if exists trg_panic_attended_role on public.panic_events;
create trigger trg_panic_attended_role before insert or update of attended_by on public.panic_events
  for each row execute function private.panic_attended_role();
update public.panic_events e set attended_role = p.role from public.profiles p
 where p.id = e.attended_by and e.attended_role is null;

-- ---------- 1. A qué sitio va un pánico (una regla) ----------
create or replace function private.panic_site_for(p_guard uuid, p_site uuid)
returns uuid
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    -- el que eligió, si es uno de sus sitios activos
    (select gs.site_id from public.guard_sites gs join public.sites s on s.id = gs.site_id and s.active
      where gs.guard_id = p_guard and gs.site_id = p_site and gs.active),
    -- el del puesto que tiene recibido ahora
    (select (private.guard_duty_now(p_guard) ->> 'site_id')::uuid),
    -- el de su turno de ahora (o el más reciente que ya empezó)
    (select sh.site_id from public.shifts sh
       join public.guard_sites gs on gs.guard_id = sh.guard_id and gs.site_id = sh.site_id and gs.active
       join public.sites s on s.id = sh.site_id and s.active
      where sh.guard_id = p_guard and not coalesce(sh.cancelled, false) and sh.starts_at <= now() + interval '2 hours'
      order by sh.starts_at desc limit 1),
    -- cualquiera de sus sitios (el primero por nombre, para que siempre sea el mismo)
    (select gs.site_id from public.guard_sites gs join public.sites s on s.id = gs.site_id and s.active
      where gs.guard_id = p_guard and gs.active order by s.name, s.id limit 1));
$$;
revoke all on function private.panic_site_for(uuid, uuid) from public, anon, authenticated;

-- ---------- 2. A quién va el SMS de respaldo (una regla) ----------
create or replace function private.panic_sms_chain(p_site uuid, p_sender uuid)
returns table(user_id uuid, name text, phone text, wave int)
language sql stable security definer set search_path = ''
as $$
  with s as (select id, company_id from public.sites where id = p_site),
  me as (select role from public.profiles where id = p_sender),
  picked as (
    select ss.supervisor_id as id, 1 as wave
      from s join public.supervisor_sites ss on ss.site_id = s.id
    union all
    select m.user_id, 1 from s cross join lateral public.panic_monitor_ids(s.company_id) m
    union all
    -- compañeros del sitio: igual que panic_audience, solo cuando lo manda un guarda
    select pp.user_id, 1 from s cross join lateral private.panic_peers(s.id, p_sender) pp
     where (select role from me) = 'guard'
    union all
    select p.id, 2 from s join public.profiles p on p.company_id = s.company_id and p.role = 'company_admin'
  )
  select distinct on (btrim(p.phone)) p.id, p.full_name, btrim(p.phone), min(k.wave) over (partition by p.id)
    from picked k join public.profiles p on p.id = k.id and p.active
   where k.id <> p_sender and nullif(btrim(coalesce(p.phone, '')), '') is not null
   order by btrim(p.phone), k.wave, p.full_name;
$$;
revoke all on function private.panic_sms_chain(uuid, uuid) from public, anon, authenticated;

-- Supervisor y administración (cola de pánico de la app): ahora con toda la cadena.
create or replace function public.panic_sms_contacts(p_site uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_role text := private.user_role()::text;
  v_company uuid := private.user_company();
  v_s public.sites%rowtype;
begin
  select * into v_s from public.sites where id = p_site and company_id = v_company and active;
  if not found or v_role not in ('supervisor', 'company_admin')
     or (v_role = 'supervisor' and not exists (select 1 from public.supervisor_sites ss where ss.site_id = p_site and ss.supervisor_id = v_uid)) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('name', c.name, 'phone', c.phone, 'wave', c.wave) order by c.wave, c.name)
                     from private.panic_sms_chain(p_site, v_uid) c), '[]'::jsonb);
end $$;
revoke all on function public.panic_sms_contacts(uuid) from public, anon;
grant execute on function public.panic_sms_contacts(uuid) to authenticated;

-- ---------- 4. Lo que el teléfono del guarda guarda para cuando no haya señal ----------
create or replace function public.panic_lane_info(p_site uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_site uuid;
  v_name text;
begin
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_site := private.panic_site_for(v_uid, p_site);
  if v_site is null then
    return jsonb_build_object('site_id', null, 'site_name', null, 'contacts', '[]'::jsonb);
  end if;
  select name into v_name from public.sites where id = v_site;
  return jsonb_build_object(
    'site_id', v_site, 'site_name', v_name,
    'contacts', coalesce((select jsonb_agg(jsonb_build_object('name', c.name, 'phone', c.phone, 'wave', c.wave) order by c.wave, c.name)
                            from private.panic_sms_chain(v_site, v_uid) c), '[]'::jsonb));
end $$;
revoke all on function public.panic_lane_info(uuid) from public, anon;
grant execute on function public.panic_lane_info(uuid) to authenticated;

-- ---------- 5. Crear el pánico: idempotente por id, y anota por dónde entró ----------
drop function if exists private.panic_create(uuid, public.app_role, public.sites, uuid, uuid, double precision,
                                             double precision, timestamptz, text);
create or replace function private.panic_create(p_uid uuid, p_role public.app_role, p_site public.sites, p_post_id uuid,
  p_id uuid, p_lat double precision, p_lng double precision, p_happened_at timestamptz, p_late_reason text,
  p_via text default 'sesion')
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_prof public.profiles%rowtype;
  v_name text;
  v_new uuid;
begin
  -- Presionado mientras la cuenta estaba desactivada: rechazado siempre, aunque hoy esté activa.
  if p_happened_at is not null and private.account_was_off_at(p_uid, least(p_happened_at, now())) then
    raise exception 'Este pánico se presionó cuando la cuenta estaba desactivada; no se envió.' using errcode = '22023';
  end if;
  if p_post_id is not null and not exists (
       select 1 from public.site_posts p where p.id = p_post_id and p.site_id = p_site.id) then
    p_post_id := null;
  end if;
  select * into v_prof from public.profiles where id = p_uid;
  v_name := v_prof.full_name;

  -- El mismo pánico puede llegar dos veces a la vez (carril del teléfono y cola de la app, o un reintento que
  -- se cruzó con la respuesta): el segundo no es un error, es "ya estaba".
  insert into public.panic_events (id, company_id, site_id, post_id, sender_id, sender_role, sender_name,
                                   sender_phone, lat, lng, happened_at, offline, late_reason, via)
  values (p_id, p_site.company_id, p_site.id, p_post_id, p_uid, p_role, v_name, v_prof.phone,
          p_lat, p_lng, private.device_time(p_happened_at), private.is_offline(p_happened_at),
          coalesce(p_late_reason, case when private.is_offline(p_happened_at) then 'atraso' end), coalesce(p_via, 'sesion'))
  on conflict (id) do nothing
  returning id into v_new;
  if v_new is null then
    if exists (select 1 from public.panic_events where id = p_id and sender_id = p_uid) then
      return p_id;
    end if;
    raise exception 'no autorizado' using errcode = '42501';
  end if;

  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
  values (p_site.company_id, p_site.id, p_post_id, case when p_role = 'guard' then p_uid end,
          'panic', p_id, 'red', 'PÁNICO',
          v_name || ' presionó el botón de pánico en ' || p_site.name
          || case when p_late_reason = 'sesion_cerrada' then '. Llegó sin sesión: su teléfono tenía la sesión cerrada.' else '' end);

  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (p_site.company_id, p_uid, 'panic_triggered', p_uid,
          p_id::text || case when p_late_reason = 'sesion_cerrada' then ' (llave de pánico, sin sesión)'
                             when p_via = 'llave' then ' (carril propio del teléfono)' else '' end);
  return p_id;
end $$;
revoke all on function private.panic_create(uuid, public.app_role, public.sites, uuid, uuid, double precision,
  double precision, timestamptz, text, text) from public, anon, authenticated;

-- ---------- Con sesión: el guarda ya no necesita tener el sitio elegido ----------
create or replace function public.trigger_panic(p_id uuid, p_site_id uuid, p_post_id uuid default null,
  p_lat double precision default null, p_lng double precision default null, p_happened_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  v_site public.sites%rowtype;
  v_old public.panic_events%rowtype;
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
  if v_role = 'guard' then
    -- El pánico no se rechaza por el sitio: si el elegido no es suyo (o no eligió), va al que dice la regla.
    select * into v_site from public.sites where id = private.panic_site_for(v_uid, p_site_id);
    if not found then
      raise exception 'Usted no tiene ningún sitio asignado: llame a su supervisor.' using errcode = '22023';
    end if;
  else
    select * into v_site from public.sites where id = p_site_id and active;
    if not found or not coalesce(
         (v_role = 'supervisor' and exists (select 1 from public.supervisor_sites ss
                                               where ss.site_id = p_site_id and ss.supervisor_id = v_uid))
         or (v_role = 'company_admin' and private.user_company() = v_site.company_id), false) then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
  end if;
  return private.panic_create(v_uid, v_role, v_site, p_post_id, p_id, p_lat, p_lng, p_happened_at, null, 'sesion');
end $$;

-- ---------- Con la llave del teléfono (una regla para ambos caminos) ----------
create or replace function private.panic_by_ticket(p_ticket text, p_id uuid, p_site_id uuid, p_post_id uuid,
  p_lat double precision, p_lng double precision, p_happened_at timestamptz, p_late_reason text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  t private.panic_tickets%rowtype;
  g public.profiles%rowtype;
  v_site public.sites%rowtype;
  v_old public.panic_events%rowtype;
begin
  if p_id is null or coalesce(p_ticket, '') = '' then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  select * into t from private.panic_tickets
   where token_hash = encode(extensions.digest(p_ticket, 'sha256'), 'hex') and issued_at > now() - interval '30 days';
  if not found then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into v_old from public.panic_events where id = p_id;
  if found then
    if v_old.sender_id is distinct from t.guard_id then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    return p_id;
  end if;
  select p.* into g from public.profiles p join public.companies c on c.id = p.company_id and c.active
   where p.id = t.guard_id and p.role = 'guard';
  -- Cuenta desactivada: rechazado siempre (Isaac, 2026-12-18).
  if not found or not g.active then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into v_site from public.sites where id = private.panic_site_for(g.id, p_site_id) and company_id = g.company_id;
  if not found then
    raise exception 'Usted no tiene ningún sitio asignado: llame a su supervisor.' using errcode = '22023';
  end if;
  -- Tope contra una llave robada: 5 pánicos con llave en 10 min.
  perform pg_advisory_xact_lock(hashtext('panic-ticket:' || g.id::text));
  if (select count(*) from public.panic_events e
       where e.sender_id = g.id and (e.via = 'llave' or e.late_reason = 'sesion_cerrada')
         and e.created_at > now() - interval '10 minutes') >= 5 then
    raise exception 'demasiados pánicos seguidos sin sesión' using errcode = '42501';
  end if;
  update private.panic_tickets set last_used_at = now() where token_hash = t.token_hash;
  return private.panic_create(g.id, 'guard', v_site, p_post_id, p_id, p_lat, p_lng, p_happened_at, p_late_reason, 'llave');
end $$;
revoke all on function private.panic_by_ticket(text, uuid, uuid, uuid, double precision, double precision, timestamptz, text)
  from public, anon, authenticated;

-- APK anterior (pánico sin sesión): misma firma, misma respuesta.
create or replace function public.trigger_panic_ticket(p_ticket text, p_id uuid, p_site_id uuid, p_post_id uuid default null,
  p_lat double precision default null, p_lng double precision default null, p_happened_at timestamptz default null)
returns uuid
language sql security definer set search_path = ''
as $$
  select private.panic_by_ticket(p_ticket, p_id, p_site_id, p_post_id, p_lat, p_lng, p_happened_at, 'sesion_cerrada');
$$;
revoke all on function public.trigger_panic_ticket(text, uuid, uuid, uuid, double precision, double precision, timestamptz) from public;
grant execute on function public.trigger_panic_ticket(text, uuid, uuid, uuid, double precision, double precision, timestamptz) to anon, authenticated;

-- ---------- 3. El carril propio del teléfono ----------
create or replace function public.panic_lane(p_ticket text, p_id uuid, p_site_id uuid default null, p_post_id uuid default null,
  p_lat double precision default null, p_lng double precision default null, p_happened_at timestamptz default null,
  p_no_session boolean default false)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v uuid;
  e public.panic_events%rowtype;
begin
  v := private.panic_by_ticket(p_ticket, p_id, p_site_id, p_post_id, p_lat, p_lng, p_happened_at,
                               case when coalesce(p_no_session, false) then 'sesion_cerrada' end);
  select * into e from public.panic_events where id = v;
  return jsonb_build_object('id', e.id, 'received_at', e.created_at, 'site_id', e.site_id,
                            'site_name', (select name from public.sites where id = e.site_id));
end $$;
revoke all on function public.panic_lane(text, uuid, uuid, uuid, double precision, double precision, timestamptz, boolean) from public;
grant execute on function public.panic_lane(text, uuid, uuid, uuid, double precision, double precision, timestamptz, boolean) to anon, authenticated;

-- El teléfono pregunta (con la llave) cómo va su pánico: solo el suyo.
create or replace function public.panic_lane_state(p_ticket text, p_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  t private.panic_tickets%rowtype;
  e public.panic_events%rowtype;
begin
  select * into t from private.panic_tickets
   where token_hash = encode(extensions.digest(coalesce(p_ticket, ''), 'sha256'), 'hex') and issued_at > now() - interval '30 days';
  if not found then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into e from public.panic_events where id = p_id and sender_id = t.guard_id;
  if not found then
    return jsonb_build_object('found', false);
  end if;
  return jsonb_build_object('found', true, 'received_at', e.created_at, 'attended', e.attended_at is not null,
                            'attended_name', e.attended_name, 'closed', e.closed_at is not null,
                            'cancelled', e.guard_cancel_at is not null);
end $$;
revoke all on function public.panic_lane_state(text, uuid) from public;
grant execute on function public.panic_lane_state(text, uuid) to anon, authenticated;

-- ---------- Pánicos viejos con el caso ya cerrado ----------
-- `closed_at` del pánico existe desde el 2026-12-05 y lo pone el cierre de su alerta (trg_panic_close_with_alert).
-- Los pánicos cuyo caso se cerró ANTES de eso quedaron con `closed_at` vacío para siempre (25 en la base real el
-- 2026-12-21, todos de prueba). La franja de pánico abierto los mostraría sin que nadie pudiera quitarlos.
-- Se les pone la hora en que se cerró su caso. Sin avisar a los teléfonos: no hay ninguna sirena que apagar.
alter table public.panic_events disable trigger trg_panic_closed_push;
update public.panic_events p
   set closed_at = coalesce(a.closed_at, a.resolved_at, a.reviewed_at, now())
  from public.alerts a
 where a.source = 'panic' and a.source_id = p.id
   and p.closed_at is null
   and (a.case_state = 'closed' or a.resolved_at is not null or a.reviewed_at is not null);
alter table public.panic_events enable trigger trg_panic_closed_push;
