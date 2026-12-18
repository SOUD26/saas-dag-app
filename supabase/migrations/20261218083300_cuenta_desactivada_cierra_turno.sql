-- Cuenta desactivada = turno cerrado y sesión cerrada (2026-12-18, prueba real de Isaac). Aditivo.
-- Causa: desactivar era solo `profiles.active = false` desde la app del administrador. Nada más reaccionaba:
--   * el turno seguía abierto (Sitios "1 de 1 en turno") y nadie recibía "Puesto sin guarda";
--   * las sesiones del teléfono seguían vivas, así que la app seguía "En turno" y su cola chocaba con "no autorizado";
--   * con la sesión cerrada (clave cambiada) el pánico se quedaba en la cola del teléfono hasta volver a entrar.
-- Corrección estructural: un disparador en `profiles` (vale para CUALQUIER camino que desactive: app, súper admin, SQL):
--   1) cierra TODAS las sesiones de la persona (igual que el cambio de clave del PR 137) y le avisa al teléfono;
--   2) si es guarda con puesto recibido: lo saca del puesto (post_holder_ends, motivo 'deactivated'), anota en la
--      bitácora del sitio y en su turno "Cuenta desactivada por X a las HH:MM", y si el puesto queda sin nadie abre
--      en el acto la roja "Puesto sin guarda" (la misma alerta y la misma llave que usa el fin de turno estricto:
--      no hay duplicado; llegar el relevo la cierra como siempre).
-- Pánico: ya no depende de la sesión (llave de pánico, sección 4). Cuenta desactivada: pendiente de decisión de Isaac.

-- ───────── 1) Nuevo motivo para "dejó de tener el puesto sin entregarlo" ─────────
alter table public.post_holder_ends drop constraint if exists post_holder_ends_reason_check;
alter table public.post_holder_ends add constraint post_holder_ends_reason_check check (reason in ('displaced', 'deactivated'));
alter table public.post_holder_ends add column if not exists note text;

-- ───────── 2) Puestos que el guarda tiene AHORA (misma regla que post_holders: un reemplazo o una baja lo sacan) ─────────
create or replace function private.guard_duty_posts(p_guard uuid)
returns table (company_id uuid, site_id uuid, site_name text, post_id uuid, post_name text)
language sql stable security definer set search_path = '' as $$
  select l.company_id, l.site_id, s.name, l.post_id, sp.name
  from (select distinct on (h.site_id) h.id, h.company_id, h.site_id, h.post_id, h.kind, h.actor_id
        from public.post_handovers h
        where h.actor_id = p_guard
          and h.created_at > now() - interval '15 days'
          and h.kind in ('reception', 'delivery')
        order by h.site_id, h.created_at desc, h.id desc) l
  join public.site_posts sp on sp.id = l.post_id and sp.active
  join public.sites s on s.id = l.site_id
  where l.kind = 'reception'
    and not exists (select 1 from public.post_holder_ends e where e.reception_id = l.id)
$$;
revoke all on function private.guard_duty_posts(uuid) from public, anon, authenticated;

-- "Otro guarda recibió su puesto" (teléfono del guarda) es solo para reemplazos, no para una baja.
create or replace function private.guard_duty_lost(p_guard uuid)
returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('post_id', e.post_id, 'post', sp.name, 'site_id', e.site_id,
                            'by', pr.full_name, 'at', e.ended_at)
    from public.post_holder_ends e
    join public.site_posts sp on sp.id = e.post_id
    left join public.profiles pr on pr.id = e.by_guard_id
   where e.guard_id = p_guard and e.reason = 'displaced' and e.ended_at > now() - interval '14 hours'
     and not exists (select 1 from public.post_handovers h
                      where h.actor_id = p_guard and h.site_id = e.site_id and h.kind in ('reception', 'delivery')
                        and h.created_at > e.ended_at)
   order by e.ended_at desc
   limit 1
$$;
revoke all on function private.guard_duty_lost(uuid) from public, anon, authenticated;

-- ───────── 3) Al desactivar una cuenta ─────────
-- Saca al guarda de los puestos que tenía, cierra su turno con el motivo y abre "Puesto sin guarda" si el puesto quedó solo.
-- Idempotente: una baja ya anotada no se repite (post_holder_ends es única por recepción).
create or replace function private.close_duty_on_deactivation(p_guard uuid, p_actor uuid, p_at timestamptz)
returns integer
language plpgsql volatile security definer set search_path = '' as $$
declare
  g public.profiles%rowtype;
  v_actor_name text;
  v_reason text;
  o record;
  v_shift uuid;
  n integer := 0;
begin
  select * into g from public.profiles where id = p_guard;
  if not found or g.role <> 'guard' or g.active then return 0; end if;
  select full_name into v_actor_name from public.profiles where id = p_actor;
  v_reason := 'Cuenta desactivada por ' || coalesce(v_actor_name, 'el sistema') || ' a las '
              || to_char(p_at at time zone private.photo_tz(), 'HH24:MI');

  for o in
    select l.id as reception_id, l.company_id, l.site_id, l.post_id, sp.name as post_name
      from (select distinct on (h.site_id) h.id, h.company_id, h.site_id, h.post_id, h.kind
              from public.post_handovers h
             where h.actor_id = p_guard and h.created_at > now() - interval '15 days' and h.kind in ('reception', 'delivery')
             order by h.site_id, h.created_at desc, h.id desc) l
      join public.site_posts sp on sp.id = l.post_id
     where l.kind = 'reception'
       and not exists (select 1 from public.post_holder_ends e where e.reception_id = l.id)
  loop
    insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason, by_guard_id, ended_at, note)
    values (o.company_id, o.site_id, o.post_id, o.reception_id, p_guard, 'deactivated', p_actor, p_at, v_reason)
    on conflict (reception_id) do nothing;
    n := n + 1;

    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), o.company_id, o.site_id, o.post_id, null, 'Sistema', null, 'relevo',
            coalesce(g.full_name, 'El guarda') || ' dejó ' || o.post_name || ': ' || v_reason || '.', p_at);

    -- El turno queda terminado, con el motivo (no es una entrega del guarda: va como 'manual').
    v_shift := private.shift_for(p_guard, o.site_id, p_at, interval '4 hours');
    perform private.shift_apply(v_shift, 'delivered', 'manual', p_at, p_actor, v_reason, null,
                                md5(o.reception_id::text || '|deactivated')::uuid, p_guard, o.site_id);

    -- Si nadie más tiene el puesto: roja "Puesto sin guarda" YA. Misma llave que el fin de turno estricto ('|left'):
    -- si después corre esa regla no crea otra; si había "No entregó el puesto" abierta, alert_one_case la sube a roja.
    -- Llegar el relevo la cierra (shift_end_close), como siempre.
    if not exists (select 1 from private.post_occupants(o.post_id)) then
      insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
      values (o.company_id, o.site_id, o.post_id, p_guard, 'relief', md5(o.reception_id::text || '|left')::uuid, 'red',
              'Puesto sin guarda',
              o.post_name || ': ' || v_reason || ' cuando tenía el puesto. Nadie tiene el puesto. Confirme quién cubre.')
      on conflict (source, source_id) do nothing;
    end if;
  end loop;
  return n;
end $$;
revoke all on function private.close_duty_on_deactivation(uuid, uuid, timestamptz) from public, anon, authenticated;

create or replace function private.on_account_deactivated() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if not (old.active and not new.active) then return null; end if;
  -- Sesiones: el teléfono deja de poder renovar su boleto y la app lo detecta (getUser) y cierra la sesión.
  delete from auth.sessions where user_id = new.id;
  -- Y sus llaves de pánico sin sesión: una cuenta dada de baja no queda con ningún camino abierto (Isaac, 2026-12-18).
  delete from private.panic_tickets where guard_id = new.id;
  begin
    perform private.push_enqueue(new.id, new.company_id, 'session_revoked', 'Su cuenta fue desactivada',
      'La empresa desactivó su cuenta. Su sesión se cerró en este teléfono.',
      'deactivated:' || new.id::text || ':' || extract(epoch from now())::bigint::text, '{}'::jsonb, interval '1 day');
  exception when others then
    raise warning 'on_account_deactivated aviso: %', sqlerrm;  -- el aviso es extra: la baja y el cierre siguen
  end;
  -- clock_timestamp: el cierre va después de cualquier registro del guarda de esta misma transacción.
  perform private.close_duty_on_deactivation(new.id, (select auth.uid()), clock_timestamp());
  return null;
end $$;
revoke all on function private.on_account_deactivated() from public, anon, authenticated;
drop trigger if exists trg_account_deactivated on public.profiles;
create trigger trg_account_deactivated after update of active on public.profiles
  for each row execute function private.on_account_deactivated();

-- Guardas que YA estaban desactivados y siguen figurando en un puesto (p. ej. la prueba de Isaac del 2026-12-18):
-- se cierran ahora, a nombre de quien los desactivó (última baja en la bitácora) y a la hora de esa baja.
do $mig$
declare g record;
begin
  for g in
    select p.id,
           (select a.actor from public.audit_log a where a.target_user = p.id and a.action = 'user_deactivated'
             order by a.at desc limit 1) as actor,
           coalesce((select a.at from public.audit_log a where a.target_user = p.id and a.action = 'user_deactivated'
             order by a.at desc limit 1), now()) as at
      from public.profiles p
     where p.role = 'guard' and not p.active
       -- solo si HOY todavía figura en turno (una recepción vieja de un guarda dado de baja hace días no abre alertas)
       and exists (select 1 from public.sites st cross join lateral private.post_holders(st.id) h
                    where st.company_id = p.company_id and h.guard_id = p.id and not h.stale)
  loop
    perform private.close_duty_on_deactivation(g.id, g.actor, g.at);
  end loop;
end $mig$;

-- Cuentas que YA estaban desactivadas: sus sesiones se cierran una vez (antes nadie las cerraba).
delete from auth.sessions where user_id in (select id from public.profiles where not active);

-- ───────── 4) El pánico NO depende de tener sesión ─────────
-- Caso real: con la sesión cerrada (clave cambiada) el teléfono ya no tiene boleto y el pánico se queda en la cola.
-- Corrección: mientras el guarda está dentro, el servidor le entrega una LLAVE DE PÁNICO (secreta, propia de ese teléfono;
-- en la base solo se guarda su huella). Si la sesión se cierra, el teléfono manda el pánico con esa llave por
-- trigger_panic_ticket, que no pide sesión. Llega como alarma normal y dice por qué llegó así.
-- Cuenta desactivada: el pánico se RECHAZA siempre (Isaac, 2026-12-18, opción 1: la baja cierra turno, sesión y llave,
-- así que un guarda dado de baja no puede hacer sonar alarmas). Su teléfono conserva las llamadas al 110/122.

-- Por qué llegó tarde o por otro camino (lo ve quien atiende): 'atraso' (el teléfono no pudo enviarlo a tiempo)
-- o 'sesion_cerrada' (llegó con la llave de pánico porque la sesión del teléfono estaba cerrada).
alter table public.panic_events add column if not exists late_reason text
  check (late_reason in ('atraso', 'sesion_cerrada'));

create table if not exists private.panic_tickets (
  token_hash text primary key,
  guard_id uuid not null references public.profiles(id) on delete cascade,
  company_id uuid not null references public.companies(id) on delete cascade,
  phone_key uuid,
  issued_at timestamptz not null default now(),
  last_used_at timestamptz
);
create index if not exists panic_tickets_guard_idx on private.panic_tickets (guard_id, issued_at desc);
alter table private.panic_tickets enable row level security;
revoke all on private.panic_tickets from public, anon, authenticated;

-- El guarda (con sesión) pide su llave. Se guardan las 3 más nuevas por guarda (un guarda puede usar 2-3 teléfonos).
create or replace function public.panic_ticket_issue(p_phone_key uuid default null)
returns text
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_company uuid;
  v_token text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_company := private.user_company();
  insert into private.panic_tickets (token_hash, guard_id, company_id, phone_key)
  values (encode(extensions.digest(v_token, 'sha256'), 'hex'), v_uid, v_company, p_phone_key);
  delete from private.panic_tickets t
   where t.guard_id = v_uid
     and t.token_hash not in (select x.token_hash from private.panic_tickets x where x.guard_id = v_uid
                               order by x.issued_at desc limit 3);
  return v_token;
end $$;
revoke all on function public.panic_ticket_issue(uuid) from public, anon;
grant execute on function public.panic_ticket_issue(uuid) to authenticated;

-- Lo común a los dos caminos: crea el pánico y su alerta roja (mismo texto y mismas reglas que trigger_panic).
create or replace function private.panic_create(
  p_uid uuid, p_role public.app_role, p_site public.sites, p_post_id uuid,
  p_id uuid, p_lat double precision, p_lng double precision, p_happened_at timestamptz, p_late_reason text)
returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_prof public.profiles%rowtype;
  v_name text;
begin
  if p_post_id is not null and not exists (
       select 1 from public.site_posts p where p.id = p_post_id and p.site_id = p_site.id) then
    p_post_id := null;
  end if;
  select * into v_prof from public.profiles where id = p_uid;
  v_name := v_prof.full_name;

  insert into public.panic_events (id, company_id, site_id, post_id, sender_id, sender_role, sender_name,
                                   sender_phone, lat, lng, happened_at, offline, late_reason)
  values (p_id, p_site.company_id, p_site.id, p_post_id, p_uid, p_role, v_name, v_prof.phone,
          p_lat, p_lng, private.device_time(p_happened_at), private.is_offline(p_happened_at),
          coalesce(p_late_reason, case when private.is_offline(p_happened_at) then 'atraso' end));

  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
  values (p_site.company_id, p_site.id, p_post_id, case when p_role = 'guard' then p_uid end,
          'panic', p_id, 'red', 'PÁNICO',
          v_name || ' presionó el botón de pánico en ' || p_site.name
          || case when p_late_reason = 'sesion_cerrada' then '. Llegó sin sesión: su teléfono tenía la sesión cerrada.' else '' end);

  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (p_site.company_id, p_uid, 'panic_triggered', p_uid,
          p_id::text || case when p_late_reason = 'sesion_cerrada' then ' (llave de pánico, sin sesión)' else '' end);
  return p_id;
end $$;
revoke all on function private.panic_create(uuid, public.app_role, public.sites, uuid, uuid, double precision, double precision, timestamptz, text) from public, anon, authenticated;

-- Misma firma y mismas reglas que la versión de 2026-11-27 (APK viejos siguen igual); ahora usa panic_create.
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
  return private.panic_create(v_uid, v_role, v_site, p_post_id, p_id, p_lat, p_lng, p_happened_at, null);
end $$;
revoke execute on function public.trigger_panic(uuid, uuid, uuid, double precision, double precision, timestamptz) from public, anon;
grant execute on function public.trigger_panic(uuid, uuid, uuid, double precision, double precision, timestamptz) to authenticated;

-- Pánico SIN sesión, con la llave de pánico del teléfono. Abierto a anon a propósito: la llave es el permiso.
-- Reintentar con el mismo id no duplica. Tope: 5 pánicos por guarda en 10 min por este camino.
create or replace function public.trigger_panic_ticket(
  p_ticket text, p_id uuid, p_site_id uuid, p_post_id uuid default null,
  p_lat double precision default null, p_lng double precision default null,
  p_happened_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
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
  select * into v_site from public.sites where id = p_site_id and active and company_id = g.company_id;
  if not found or not exists (select 1 from public.guard_sites gs
                               where gs.site_id = p_site_id and gs.guard_id = g.id and gs.active) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  perform pg_advisory_xact_lock(hashtext('panic-ticket:' || g.id::text));
  if (select count(*) from public.panic_events e
       where e.sender_id = g.id and e.late_reason = 'sesion_cerrada' and e.created_at > now() - interval '10 minutes') >= 5 then
    raise exception 'demasiados pánicos seguidos sin sesión' using errcode = '42501';
  end if;
  update private.panic_tickets set last_used_at = now() where token_hash = t.token_hash;
  return private.panic_create(g.id, 'guard', v_site, p_post_id, p_id, p_lat, p_lng, p_happened_at, 'sesion_cerrada');
end $$;
revoke all on function public.trigger_panic_ticket(text, uuid, uuid, uuid, double precision, double precision, timestamptz) from public;
grant execute on function public.trigger_panic_ticket(text, uuid, uuid, uuid, double precision, double precision, timestamptz) to anon, authenticated;
