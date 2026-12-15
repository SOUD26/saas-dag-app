-- Tanda 1 (Isaac, 2026-12-15). Cuatro partes, todo solo agrega (el historial no se borra):
--  1) Novedad del guarda = nota de bitácora: sin alerta, sin sonido, sin escalera, sin push. Contador discreto para
--     supervisor/admin/monitoreo, el cliente solo ve las que supervisor/admin marquen, y "Esto es un incidente"
--     la vuelve alerta real (que avisa de inmediato por el aviso normal de alertas).
--  2) Teléfonos personales por sitio: heredar de la empresa / permitir / solo registrados. Solo el inicio de turno.
--  3) Un solo número de caso por incidente: el informe del guarda se adjunta al caso abierto (ya no abre otra tarjeta).
--     "Parte" pasa a llamarse "Informe del guarda".
--  4) Guarda fantasma: un registro que el servidor rechaza ya no se pierde en silencio: la app lo reporta y queda
--     como alerta para supervisor/admin (public.report_rejected_op).

-- ───────────────────────── 1) Novedades ─────────────────────────
alter table public.site_log
  add column if not exists client_visible boolean not null default false,
  add column if not exists client_visible_by uuid references public.profiles(id) on delete set null,
  add column if not exists converted_at timestamptz,
  add column if not exists converted_by uuid references public.profiles(id) on delete set null;

-- Hasta dónde leyó cada persona las novedades de cada sitio (solo para el contador discreto).
create table if not exists public.site_log_seen (
  user_id uuid not null references public.profiles(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  seen_at timestamptz not null default now(),
  primary key (user_id, site_id)
);
alter table public.site_log_seen enable row level security;
revoke all on public.site_log_seen from anon, authenticated;
-- Sin políticas: todo pasa por las funciones de abajo.

-- Quién ve las novedades de un sitio: admin de la empresa, supervisor del sitio, monitoreo de la empresa.
create or replace function private.novelty_can_see(p_site uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select private.is_admin_of(s.company_id)
        or (private.user_role() = 'supervisor' and private.sees_site(s.id))
        or (private.user_role() = 'monitoreo' and private.monitor_company() = s.company_id)
      from public.sites s where s.id = p_site and s.active), false)
$$;

-- Quién decide qué ve el cliente: admin o el supervisor del sitio (monitoreo solo mira y convierte).
create or replace function private.novelty_can_manage(p_site uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select private.is_admin_of(s.company_id)
        or (private.user_role() = 'supervisor' and private.sees_site(s.id))
      from public.sites s where s.id = p_site and s.active), false)
$$;
revoke all on function private.novelty_can_see(uuid), private.novelty_can_manage(uuid) from public, anon;
grant execute on function private.novelty_can_see(uuid), private.novelty_can_manage(uuid) to authenticated;

-- Contador: novedades de los últimos 7 días que esta persona aún no ha abierto (no cuenta las suyas).
create or replace function public.novelty_counts()
returns table (site_id uuid, unseen integer)
language sql stable security definer set search_path = '' as $$
  select l.site_id, count(*)::integer
    from public.site_log l
    left join public.site_log_seen sn on sn.user_id = (select auth.uid()) and sn.site_id = l.site_id
   where l.category = 'novedad'
     and l.created_at > now() - interval '7 days'
     and (sn.seen_at is null or l.created_at > sn.seen_at)
     and l.author_id is distinct from (select auth.uid())
     and private.novelty_can_see(l.site_id)
   group by l.site_id
$$;

create or replace function public.novelty_mark_seen(p_site uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not private.novelty_can_see(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  insert into public.site_log_seen (user_id, site_id, seen_at)
  values ((select auth.uid()), p_site, now())
  on conflict (user_id, site_id) do update set seen_at = excluded.seen_at;
end $$;

create or replace function public.site_novelties(p_site uuid, p_limit integer default 50)
returns table (id uuid, body text, happened_at timestamptz, created_at timestamptz, author_name text,
               client_visible boolean, converted_at timestamptz, case_no bigint, is_new boolean)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_seen timestamptz;
begin
  if not private.novelty_can_see(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select sn.seen_at into v_seen from public.site_log_seen sn
   where sn.user_id = (select auth.uid()) and sn.site_id = p_site;
  return query
  select l.id, l.body, l.happened_at, l.created_at, coalesce(l.author_name, p.full_name),
         l.client_visible, l.converted_at, a.case_no::bigint,
         (v_seen is null or l.created_at > v_seen) and l.author_id is distinct from (select auth.uid())
    from public.site_log l
    left join public.profiles p on p.id = l.author_id
    left join public.alerts a on a.source = 'other' and a.source_id = l.id
   where l.site_id = p_site and l.category = 'novedad'
   order by l.happened_at desc
   limit greatest(1, least(coalesce(p_limit, 50), 200));
end $$;

create or replace function public.novelty_set_visible(p_id uuid, p_visible boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v public.site_log%rowtype;
begin
  select * into v from public.site_log where id = p_id and category = 'novedad';
  if not found or not private.novelty_can_manage(v.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  update public.site_log
     set client_visible = coalesce(p_visible, false),
         client_visible_by = case when coalesce(p_visible, false) then (select auth.uid()) end
   where id = p_id and client_visible is distinct from coalesce(p_visible, false);
  if found then
    insert into public.audit_log (company_id, actor, action, detail)
    values (v.company_id, (select auth.uid()), 'novelty_client_visible', p_id::text || ':' || coalesce(p_visible, false)::text);
  end if;
end $$;

-- "Esto es un incidente": la novedad se vuelve alerta real (naranja, con su número de caso) y avisa de inmediato
-- por el aviso normal de alertas. La novedad original no se toca: solo queda anotado quién la convirtió y cuándo.
create or replace function public.novelty_to_incident(p_id uuid, p_note text default null) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v public.site_log%rowtype;
  v_uid uuid := (select auth.uid());
  v_alert uuid;
  v_name text;
  v_note text := left(nullif(btrim(coalesce(p_note, '')), ''), 300);
begin
  select * into v from public.site_log where id = p_id and category = 'novedad';
  if not found or not private.novelty_can_see(v.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select a.id into v_alert from public.alerts a where a.source = 'other' and a.source_id = p_id;
  if v_alert is not null then
    return v_alert;  -- ya era incidente: el mismo caso
  end if;
  select p.full_name into v_name from public.profiles p where p.id = v_uid;
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
  values (v.company_id, v.site_id, v.post_id,
          (select p.id from public.profiles p where p.id = v.author_id and p.role = 'guard'),
          'other', p_id, 'orange', 'Novedad convertida en incidente',
          left(v.body || coalesce(' · Nota: ' || v_note, ''), 500))
  on conflict (source, source_id) do nothing
  returning id into v_alert;
  if v_alert is null then
    select a.id into v_alert from public.alerts a where a.source = 'other' and a.source_id = p_id;
    return v_alert;
  end if;
  update public.site_log set converted_at = now(), converted_by = v_uid where id = p_id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (v.company_id, v_alert, v.site_id, v_uid, v_name, private.alert_actor_role(), 'timeline',
          left('Convertida en incidente por ' || coalesce(v_name, 'el personal') || coalesce(' · ' || v_note, ''), 600));
  insert into public.audit_log (company_id, actor, action, detail)
  values (v.company_id, v_uid, 'novelty_to_incident', p_id::text);
  return v_alert;
end $$;

-- Cliente: solo las novedades que supervisor/admin marcaron visibles, de SUS sitios. Sin nombre del guarda.
create or replace function public.client_novelties(p_site uuid default null, p_limit integer default 100)
returns table (id uuid, site_id uuid, site_name text, body text, happened_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_client uuid := private.user_client();
  v_co uuid := private.user_company();
begin
  if private.user_role() is distinct from 'client' or v_client is null or v_co is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return query
  select l.id, l.site_id, s.name, l.body, l.happened_at
    from public.site_log l
    join public.sites s on s.id = l.site_id
   where s.client_id = v_client and s.company_id = v_co and l.company_id = v_co
     and s.active and s.status = 'approved'
     and l.category = 'novedad' and l.client_visible
     and (p_site is null or l.site_id = p_site)
   order by l.happened_at desc
   limit greatest(1, least(coalesce(p_limit, 100), 300));
end $$;

revoke all on function public.novelty_counts(), public.novelty_mark_seen(uuid), public.site_novelties(uuid, integer),
  public.novelty_set_visible(uuid, boolean), public.novelty_to_incident(uuid, text),
  public.client_novelties(uuid, integer) from public, anon;
grant execute on function public.novelty_counts(), public.novelty_mark_seen(uuid), public.site_novelties(uuid, integer),
  public.novelty_set_visible(uuid, boolean), public.novelty_to_incident(uuid, text),
  public.client_novelties(uuid, integer) to authenticated;

-- ───────────────────────── 2) Teléfonos personales por sitio ─────────────────────────
alter table public.sites
  add column if not exists phones_policy text not null default 'inherit'
    check (phones_policy in ('inherit', 'allow', 'registered_only'));

-- ¿Este sitio exige teléfono registrado para iniciar turno? El valor de la empresa es el de por defecto.
create or replace function private.phones_required_for(p_company uuid, p_site uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select case coalesce((select s.phones_policy from public.sites s where s.id = p_site and s.company_id = p_company), 'inherit')
           when 'allow' then false
           when 'registered_only' then true
           else coalesce((select c.phones_required from public.companies c where c.id = p_company), false)
         end
$$;
revoke all on function private.phones_required_for(uuid, uuid) from public, anon;
grant execute on function private.phones_required_for(uuid, uuid) to authenticated;

create or replace function public.site_phones_policy(p_site uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  s public.sites%rowtype;
  c boolean;
begin
  select * into s from public.sites where id = p_site;
  if not found or not coalesce(private.is_admin_of(s.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select co.phones_required into c from public.companies co where co.id = s.company_id;
  return jsonb_build_object('policy', s.phones_policy, 'company_required', coalesce(c, false),
                            'effective', private.phones_required_for(s.company_id, s.id));
end $$;

create or replace function public.set_site_phones_policy(p_site uuid, p_policy text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  s public.sites%rowtype;
begin
  if p_policy is null or p_policy not in ('inherit', 'allow', 'registered_only') then
    raise exception 'opción inválida' using errcode = '22023';
  end if;
  select * into s from public.sites where id = p_site;
  if not found or not coalesce(private.is_admin_of(s.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  update public.sites set phones_policy = p_policy where id = p_site and phones_policy is distinct from p_policy;
  if found then
    insert into public.audit_log (company_id, actor, action, detail)
    values (s.company_id, (select auth.uid()), 'site_phones_policy_set', p_site::text || ':' || p_policy);
  end if;
end $$;
revoke all on function public.site_phones_policy(uuid), public.set_site_phones_policy(uuid, text) from public, anon;
grant execute on function public.site_phones_policy(uuid), public.set_site_phones_policy(uuid, text) to authenticated;

-- phone_check ahora puede decir cómo está el teléfono frente a un SITIO (sin sitio, frente a la empresa, igual que antes).
drop function if exists public.phone_check(uuid);
create or replace function public.phone_check(p_phone_key uuid, p_site uuid default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_co uuid;
  v_status text;
begin
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select p.company_id into v_co from public.profiles p where p.id = v_uid and p.active;
  if v_co is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  update public.company_phones set last_seen_at = now()
   where company_id = v_co and phone_key = p_phone_key
   returning status into v_status;
  return jsonb_build_object('required', private.phones_required_for(v_co, p_site), 'status', v_status);
end $$;
revoke all on function public.phone_check(uuid, uuid) from public, anon;
grant execute on function public.phone_check(uuid, uuid) to authenticated;

-- record_verification: igual que antes; el candado ahora mira la regla del SITIO (que hereda la de la empresa).
create or replace function public.record_verification(
  p_client_id uuid, p_site_id uuid, p_device_id uuid, p_kind text, p_method text, p_face_score real,
  p_matched_guard_id uuid, p_lat double precision, p_lng double precision, p_fallback_reason text,
  p_photo_path text, p_happened_at timestamptz default null, p_phone_key uuid default null)
returns table (r_id uuid, r_within boolean, r_flagged boolean, r_reason text)
language plpgsql security definer set search_path = '' as $$
declare
  v public.shift_verifications%rowtype;
  rec record;
  v_co uuid;
begin
  if p_client_id is not null then
    select * into v from public.shift_verifications where client_id = p_client_id;
    if found then
      if v.guard_id is distinct from (select auth.uid()) then
        raise exception 'no autorizado' using errcode = '42501';
      end if;
      return query select v.id, v.within_perimeter, v.flagged, v.flag_reason;
      return;
    end if;
  end if;
  if p_kind = 'shift_start' and not private.is_offline(p_happened_at) then
    select p.company_id into v_co from public.profiles p where p.id = (select auth.uid());
    if private.phones_required_for(v_co, p_site_id)
       and not exists (select 1 from public.company_phones f
                        where f.company_id = v_co and f.phone_key = p_phone_key and f.status = 'approved') then
      raise exception 'teléfono no registrado' using errcode = '22023';
    end if;
  end if;
  select * into rec from public.register_verification(p_site_id, p_device_id, p_kind, p_method, p_face_score,
                                                     p_matched_guard_id, p_lat, p_lng, p_fallback_reason, p_photo_path);
  update public.shift_verifications
     set client_id = p_client_id, happened_at = private.device_time(p_happened_at), offline = private.is_offline(p_happened_at)
   where id = rec.r_id;
  return query select rec.r_id, rec.r_within, rec.r_flagged, rec.r_reason;
end $$;
revoke all on function public.record_verification(uuid, uuid, uuid, text, text, real, uuid, double precision, double precision, text, text, timestamptz, uuid) from public, anon;
grant execute on function public.record_verification(uuid, uuid, uuid, text, text, real, uuid, double precision, double precision, text, text, timestamptz, uuid) to authenticated;

-- ───────────────────────── 3) Un solo número de caso: "Informe del guarda" ─────────────────────────
create or replace function public.submit_incident_report(p_id uuid, p_site_id uuid, p_panic_id uuid, p_data jsonb,
                                                         p_happened_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_site public.sites%rowtype;
  v_post uuid;
  v_what text := left(private.norm_text(p_data ->> 'what'), 2000);
  v_who text := left(private.norm_text(p_data ->> 'who'), 300);
  v_case text := left(private.norm_text(p_data ->> 'case_number'), 60);
  v_inj boolean := (p_data ->> 'injured')::boolean;
  v_shots boolean := (p_data ->> 'shots')::boolean;
  v_pol boolean := (p_data ->> 'police_came')::boolean;
  v_panic uuid := p_panic_id;
  v_body text;
  v_red boolean;
  v_case_row public.alerts%rowtype;  -- el caso al que pertenece este informe
  u uuid;
begin
  if p_id is null or jsonb_typeof(coalesce(p_data, 'null'::jsonb)) <> 'object' then
    raise exception 'datos inválidos' using errcode = '22023';
  end if;
  if exists (select 1 from public.incident_reports where id = p_id) then
    if not exists (select 1 from public.incident_reports where id = p_id and guard_id = v_uid) then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    return p_id;
  end if;
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select s.* into v_site from public.sites s
    join public.guard_sites gs on gs.site_id = s.id
   where s.id = p_site_id and s.active and gs.guard_id = v_uid and gs.active;
  if not found then
    raise exception 'guarda no asignado a este sitio' using errcode = '42501';
  end if;
  if v_what is null or length(v_what) < 3 then
    raise exception 'cuente qué pasó' using errcode = '22023';
  end if;
  if v_panic is not null and not exists (
       select 1 from public.panic_events pe where pe.id = v_panic and pe.sender_id = v_uid and pe.site_id = p_site_id) then
    v_panic := null;
  end if;
  if v_panic is not null then
    select * into v_case_row from public.alerts where source = 'panic' and source_id = v_panic;
  end if;
  -- Un solo número por incidente: sin pánico indicado, el informe va al pánico ABIERTO de este sitio
  -- (el del propio guarda primero), no a una tarjeta nueva.
  if v_case_row.id is null then
    select a.* into v_case_row from public.alerts a
     where a.site_id = p_site_id and a.source = 'panic' and a.case_state <> 'closed'
       and a.resolved_at is null and a.reviewed_at is null
       and a.created_at > now() - interval '24 hours'
     order by (a.guard_id = v_uid) desc nulls last, a.created_at desc
     limit 1;
    if v_case_row.id is not null and v_panic is null and exists (
         select 1 from public.panic_events pe
          where pe.id = v_case_row.source_id and pe.sender_id = v_uid
            and not exists (select 1 from public.incident_reports ir where ir.panic_event_id = pe.id)) then
      v_panic := v_case_row.source_id;  -- era su propio pánico sin informe: se le quita lo pendiente
    end if;
  end if;
  if v_case_row.id is null then
    -- Sin caso abierto: el pánico propio más reciente (12 h), aunque ya esté cerrado. Mismo número, sin reabrir.
    select a.* into v_case_row from public.alerts a
     where a.site_id = p_site_id and a.source = 'panic' and a.guard_id = v_uid
       and a.created_at > now() - interval '12 hours'
     order by a.created_at desc limit 1;
  end if;
  if v_panic is not null and exists (select 1 from public.incident_reports where panic_event_id = v_panic) then
    v_panic := null;  -- ya tenía informe: este queda como otro informe del mismo caso
  end if;
  select pe.post_id into v_post from public.panic_events pe where pe.id = v_panic;

  insert into public.incident_reports (id, company_id, site_id, post_id, guard_id, panic_event_id, what, injured, shots,
                                       who, police_came, case_number, happened_at, offline)
  values (p_id, v_site.company_id, p_site_id, v_post, v_uid, v_panic, v_what, v_inj, v_shots, v_who, v_pol, v_case,
          private.device_time(p_happened_at), private.is_offline(p_happened_at));

  v_body := left('Informe del guarda' || case when v_case_row.id is not null then ' (caso #' || coalesce(v_case_row.case_no::text, '?') || ')' else '' end
    || ': ' || v_what
    || case when v_inj then ' · HAY HERIDOS' when v_inj is false then ' · sin heridos' else '' end
    || case when v_shots then ' · hubo disparos o armas' else '' end
    || coalesce(' · Quién: ' || v_who, '')
    || case when v_pol then ' · llegó la PNC' when v_pol is false then ' · no llegó la PNC' else '' end
    || coalesce(' · Denuncia/caso: ' || v_case, ''), 2000);
  insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at, offline)
  values (gen_random_uuid(), v_site.company_id, p_site_id, v_post, v_uid, 'incidente', v_body,
          private.device_time(p_happened_at), private.is_offline(p_happened_at));

  v_red := coalesce(v_inj, false) or coalesce(v_shots, false);
  if v_case_row.id is not null then
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (v_case_row.company_id, v_case_row.id, p_site_id, v_uid,
            (select full_name from public.profiles where id = v_uid), 'guard', 'timeline', left(v_body, 600));
    if v_case_row.case_state <> 'closed' and v_case_row.resolved_at is null and v_case_row.reviewed_at is null then
      -- Caso abierto: el informe se adjunta aquí. Si trae heridos o armas, el MISMO caso sube a rojo.
      if v_red and v_case_row.severity <> 'red' then
        update public.alerts set severity = 'red' where id = v_case_row.id;
      end if;
    elsif v_red then
      -- Caso ya cerrado: NO se reabre ni nace otro número (el historial es uno solo). Pero heridos o armas son
      -- información nueva y grave: se avisa de inmediato a quien atiende las alertas del sitio.
      begin
        for u in select * from private.alert_recipients(v_site.company_id, p_site_id) loop
          if u is distinct from v_uid then
            perform private.push_enqueue(
              u, v_site.company_id, 'alert',
              '🔴 Informe del guarda con heridos o armas',
              v_site.name || ' · caso #' || coalesce(v_case_row.case_no::text, '?') || ' (cerrado): ' || left(v_what, 200),
              'report:' || p_id::text || ':' || u::text,
              jsonb_build_object('site_id', p_site_id, 'alert_id', v_case_row.id),
              interval '6 hours');
          end if;
        end loop;
      exception when others then
        raise warning 'informe del guarda: %', sqlerrm;
      end;
    end if;
    return p_id;
  end if;
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
  values (v_site.company_id, p_site_id, v_post, v_uid, 'other', p_id,
          case when v_red then 'red' else 'orange' end,
          case when v_red then 'Informe del guarda: heridos o armas' else 'Informe del guarda' end,
          left(v_body, 500))
  on conflict (source, source_id) do nothing;
  return p_id;
end $$;

-- ───────────────────────── 4) Registro rechazado: nunca en silencio ─────────────────────────
-- El teléfono del guarda avisa aquí cada registro que el servidor no aceptó (p. ej. el inicio de turno). Queda como
-- alerta naranja con el motivo y avisa al supervisor (o al administrador) por el aviso normal de alertas.
-- Idempotente por el id del registro.
create or replace function public.report_rejected_op(p_id uuid, p_site_id uuid, p_kind text, p_label text,
                                                     p_error text, p_happened_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_site public.sites%rowtype;
  v_alert uuid;
begin
  if p_id is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select a.id into v_alert from public.alerts a where a.source = 'other' and a.source_id = p_id;
  if v_alert is not null then
    return v_alert;
  end if;
  select s.* into v_site from public.sites s
    join public.guard_sites gs on gs.site_id = s.id
   where s.active and gs.guard_id = v_uid and gs.active and (p_site_id is null or s.id = p_site_id)
   order by (s.id = p_site_id) desc nulls last
   limit 1;
  if not found then
    raise exception 'guarda no asignado a este sitio' using errcode = '42501';
  end if;
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
  values (v_site.company_id, v_site.id, v_uid, 'other', p_id, 'orange',
          left('Registro no aceptado: ' || coalesce(nullif(btrim(p_label), ''), coalesce(p_kind, 'registro')), 120),
          left('El servidor rechazó este registro del guarda y NO quedó guardado: ' || coalesce(nullif(btrim(p_error), ''), 'sin motivo')
               || ' (' || coalesce(p_kind, '?') || coalesce(', hora del teléfono ' || to_char(p_happened_at at time zone 'America/Guatemala', 'HH24:MI'), '') || ')', 500))
  on conflict (source, source_id) do nothing
  returning id into v_alert;
  return v_alert;
end $$;
revoke all on function public.report_rejected_op(uuid, uuid, text, text, text, timestamptz) from public, anon;
grant execute on function public.report_rejected_op(uuid, uuid, text, text, text, timestamptz) to authenticated;
