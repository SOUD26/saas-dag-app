-- Monitoreo 24/7 (plan en `plan-monitoreo`, decisiones de Isaac 2026-11-28).
-- Rol `monitoreo` (valor de enum en la migración anterior), turnos con señal de vida y de presencia,
-- relevo por código (un supervisor cubre con SU usuario) y lectura de la central sobre toda su empresa.
-- El monitoreo NO ve fichas de RR. HH., documentos del personal ni fotos del DPI: solo se le abren, una por una,
-- sitios, alertas, bitácora y pánicos. `private.sees_site` no se toca (la usan 19 migraciones).

alter table public.companies
  add column if not exists monitoring_required boolean not null default false,
  add column if not exists monitor_presence_minutes int not null default 20
    check (monitor_presence_minutes between 5 and 120);

-- ---------------------------------------------------------------------------
create table public.monitor_covers (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id),
  user_id uuid not null references public.profiles(id),
  granted_by uuid,
  expires_at timestamptz not null,
  ended_at timestamptz,
  created_at timestamptz not null default now()
);
create index monitor_covers_user_idx on public.monitor_covers (user_id) where ended_at is null;

create table public.monitor_codes (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id),
  code text not null,
  cover_hours int not null default 12 check (cover_hours between 1 and 24),
  created_by uuid not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  used_by uuid,
  used_at timestamptz
);
create unique index monitor_codes_code_idx on public.monitor_codes (code) where used_at is null;

create table public.monitor_shifts (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id),
  user_id uuid not null references public.profiles(id),
  via text not null check (via in ('role', 'cover')),
  started_at timestamptz not null default now(),
  last_beat_at timestamptz not null default now(),
  last_presence_at timestamptz not null default now(),
  ended_at timestamptz,
  end_reason text
);
create unique index monitor_shifts_one_open on public.monitor_shifts (user_id) where ended_at is null;
create index monitor_shifts_company_idx on public.monitor_shifts (company_id, started_at desc);

create table public.monitor_events (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id),
  user_id uuid,
  kind text not null,
  detail text,
  at timestamptz not null default now()
);
create index monitor_events_company_idx on public.monitor_events (company_id, at desc);
create index monitor_events_user_idx on public.monitor_events (user_id, kind, at desc);

alter table public.monitor_covers enable row level security;
alter table public.monitor_codes enable row level security;
alter table public.monitor_shifts enable row level security;
alter table public.monitor_events enable row level security;

-- Turnos y eventos: los ve el administrador de la empresa (y el súper admin); el operador ve los suyos.
create policy monitor_shifts_select on public.monitor_shifts for select to authenticated
  using (private.is_admin_of(company_id) or user_id = (select auth.uid()));
create policy monitor_events_select on public.monitor_events for select to authenticated
  using (private.is_admin_of(company_id));

revoke all on public.monitor_covers, public.monitor_codes from anon, authenticated;
revoke all on public.monitor_shifts, public.monitor_events from anon;
revoke insert, update, delete, truncate, references, trigger
  on public.monitor_shifts, public.monitor_events from authenticated;

-- ---------------------------------------------------------------------------
-- ¿De qué empresa es monitoreo quien llama? (rol `monitoreo`, o supervisor con un relevo vigente)
create or replace function private.monitor_company() returns uuid
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select p.company_id from public.profiles p
       join public.companies c on c.id = p.company_id
      where p.id = (select auth.uid()) and p.active and c.active and p.role = 'monitoreo'),
    (select p.company_id from public.profiles p
       join public.companies c on c.id = p.company_id
      where p.id = (select auth.uid()) and p.active and c.active and p.role = 'supervisor'
        and exists (select 1 from public.monitor_covers mc
                     where mc.user_id = p.id and mc.company_id = p.company_id
                       and mc.ended_at is null and mc.expires_at > now())))
$$;
revoke execute on function private.monitor_company() from public, anon;
grant execute on function private.monitor_company() to authenticated;

-- Operadores de turno ahora: turno abierto, latido de hace menos de 2 min y presencia confirmada dentro del plazo.
create or replace function private.monitor_on_duty(p_company uuid) returns setof uuid
language sql stable security definer set search_path = '' as $$
  select s.user_id from public.monitor_shifts s
  join public.companies c on c.id = s.company_id
  where s.company_id = p_company and s.ended_at is null
    and s.last_beat_at > now() - interval '2 minutes'
    and s.last_presence_at > now() - make_interval(mins => c.monitor_presence_minutes + 2)
$$;
revoke execute on function private.monitor_on_duty(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Turno de monitoreo
create or replace function public.monitor_start() returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_co uuid := private.monitor_company();
  v_id uuid := gen_random_uuid();
begin
  if v_co is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  update public.monitor_shifts set ended_at = now(), end_reason = 'reemplazado'
   where user_id = v_uid and ended_at is null;
  insert into public.monitor_shifts (id, company_id, user_id, via)
  values (v_id, v_co, v_uid, case when private.user_role() = 'monitoreo' then 'role' else 'cover' end);
  insert into public.monitor_events (company_id, user_id, kind) values (v_co, v_uid, 'start');
  return v_id;
end $$;

create or replace function public.monitor_end() returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_co uuid;
begin
  update public.monitor_shifts set ended_at = now(), end_reason = 'manual'
   where user_id = v_uid and ended_at is null returning company_id into v_co;
  if v_co is not null then
    insert into public.monitor_events (company_id, user_id, kind) values (v_co, v_uid, 'end');
  end if;
end $$;

-- Latido (cada minuto). p_present = hubo actividad de la persona (o contestó "Sigo aquí").
-- p_missed = no contestó el aviso de presencia (queda registrado).
create or replace function public.monitor_beat(p_present boolean default true, p_missed boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_co uuid := private.monitor_company();
  v_id uuid;
  v_min int;
begin
  if v_co is null then
    update public.monitor_shifts set ended_at = now(), end_reason = 'sin_permiso'
     where user_id = v_uid and ended_at is null;
    return jsonb_build_object('on_duty', false, 'reason', 'sin_permiso');
  end if;
  update public.monitor_shifts
     set last_beat_at = now(),
         last_presence_at = case when p_present and not p_missed then now() else last_presence_at end
   where user_id = v_uid and ended_at is null
   returning id into v_id;
  if v_id is null then
    return jsonb_build_object('on_duty', false, 'reason', 'sin_turno');
  end if;
  if p_missed then
    insert into public.monitor_events (company_id, user_id, kind) values (v_co, v_uid, 'presence_missed');
  end if;
  select monitor_presence_minutes into v_min from public.companies where id = v_co;
  return jsonb_build_object('on_duty', true, 'presence_minutes', v_min);
end $$;

-- ---------------------------------------------------------------------------
-- Relevo por código: lo genera el administrador o el operador de turno (nunca el propio supervisor).
create or replace function public.monitor_code_create(p_cover_hours int default 12) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  v_co uuid := private.user_company();
  v_alpha constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  v_code text;
  v_exp timestamptz := now() + interval '12 hours';
  i int;
  h text;
begin
  if v_co is null or not coalesce(
       v_role = 'company_admin'
       or (v_role = 'monitoreo' and v_uid in (select private.monitor_on_duty(v_co))), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_cover_hours not between 1 and 24 then
    raise exception 'horas inválidas' using errcode = '22023';
  end if;
  loop
    v_code := '';
    h := replace(gen_random_uuid()::text, '-', '');
    for i in 1..8 loop
      v_code := v_code || substr(v_alpha, 1 + (get_byte(decode(substr(h, 2 * i - 1, 2), 'hex'), 0) % 32), 1);
    end loop;
    exit when not exists (select 1 from public.monitor_codes where code = v_code and used_at is null);
  end loop;
  insert into public.monitor_codes (company_id, code, cover_hours, created_by, expires_at)
  values (v_co, v_code, p_cover_hours, v_uid, v_exp);
  insert into public.monitor_events (company_id, user_id, kind, detail)
  values (v_co, v_uid, 'code_created', 'cubre ' || p_cover_hours || ' h');
  return jsonb_build_object('code', v_code, 'expires_at', v_exp, 'cover_hours', p_cover_hours);
end $$;

create or replace function public.monitor_code_redeem(p_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_co uuid := private.user_company();
  v_code text := upper(regexp_replace(coalesce(p_code, ''), '\s', '', 'g'));
  c public.monitor_codes%rowtype;
  v_exp timestamptz;
begin
  if private.user_role() is distinct from 'supervisor' or v_co is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if (select count(*) from public.monitor_events
       where user_id = v_uid and kind = 'code_failed' and at > now() - interval '15 minutes') >= 5 then
    return jsonb_build_object('ok', false, 'reason', 'bloqueado');
  end if;
  select * into c from public.monitor_codes
   where code = v_code and used_at is null and expires_at > now() and company_id = v_co
   for update;
  if not found then
    insert into public.monitor_events (company_id, user_id, kind) values (v_co, v_uid, 'code_failed');
    return jsonb_build_object('ok', false, 'reason', 'invalido');
  end if;
  v_exp := now() + make_interval(hours => c.cover_hours);
  update public.monitor_codes set used_by = v_uid, used_at = now() where id = c.id;
  update public.monitor_covers set ended_at = now() where user_id = v_uid and ended_at is null;
  insert into public.monitor_covers (company_id, user_id, granted_by, expires_at)
  values (v_co, v_uid, c.created_by, v_exp);
  insert into public.monitor_events (company_id, user_id, kind, detail)
  values (v_co, v_uid, 'code_used', 'código de ' || c.created_by::text);
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_co, v_uid, 'monitor_cover_started', c.created_by, 'hasta ' || v_exp::text);
  return jsonb_build_object('ok', true, 'expires_at', v_exp);
end $$;

create or replace function public.monitor_cover_end() returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
begin
  update public.monitor_covers set ended_at = now() where user_id = v_uid and ended_at is null;
  update public.monitor_shifts set ended_at = now(), end_reason = 'relevo_terminado'
   where user_id = v_uid and ended_at is null and via = 'cover';
end $$;

-- Quién está de turno ahora (administrador y central)
create or replace function public.monitor_status() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_co uuid := coalesce(private.monitor_company(),
                        case when private.user_role() = 'company_admin' then private.user_company() end);
begin
  if v_co is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  return jsonb_build_object(
    'required', (select monitoring_required from public.companies where id = v_co),
    'presence_minutes', (select monitor_presence_minutes from public.companies where id = v_co),
    'operators', (select count(*) from public.profiles where company_id = v_co and role = 'monitoreo' and active),
    'on_duty', (select coalesce(jsonb_agg(jsonb_build_object(
                  'id', p.id, 'name', p.full_name, 'since', s.started_at, 'via', s.via)), '[]'::jsonb)
                from public.monitor_shifts s join public.profiles p on p.id = s.user_id
                where s.company_id = v_co and s.id in (
                  select s2.id from public.monitor_shifts s2
                  where s2.company_id = v_co and s2.user_id in (select private.monitor_on_duty(v_co))
                    and s2.ended_at is null)));
end $$;

-- Configuración de la empresa: ¿tiene monitoreo?, minutos de presencia
create or replace function public.set_monitoring(p_company uuid, p_required boolean, p_presence_minutes int default 20)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not coalesce(private.is_admin_of(p_company), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_presence_minutes not between 5 and 120 then
    raise exception 'minutos inválidos' using errcode = '22023';
  end if;
  update public.companies set monitoring_required = p_required, monitor_presence_minutes = p_presence_minutes
   where id = p_company;
  insert into public.audit_log (company_id, actor, action, detail)
  values (p_company, (select auth.uid()), 'monitoring_set', p_required::text || ' / ' || p_presence_minutes);
end $$;

revoke execute on function public.monitor_start(), public.monitor_end(), public.monitor_beat(boolean, boolean),
  public.monitor_code_create(int), public.monitor_code_redeem(text), public.monitor_cover_end(),
  public.monitor_status(), public.set_monitoring(uuid, boolean, int) from public, anon;
grant execute on function public.monitor_start(), public.monitor_end(), public.monitor_beat(boolean, boolean),
  public.monitor_code_create(int), public.monitor_code_redeem(text), public.monitor_cover_end(),
  public.monitor_status(), public.set_monitoring(uuid, boolean, int) to authenticated;

-- ---------------------------------------------------------------------------
-- Lectura de la central: solo estas cuatro tablas, solo su empresa (políticas nuevas, se suman a las existentes)
create policy sites_select_monitor on public.sites for select to authenticated
  using (company_id = (select private.monitor_company()));
create policy alerts_select_monitor on public.alerts for select to authenticated
  using (company_id = (select private.monitor_company()));
create policy site_log_select_monitor on public.site_log for select to authenticated
  using (company_id = (select private.monitor_company()));
create policy panic_events_select_monitor on public.panic_events for select to authenticated
  using (company_id = (select private.monitor_company()));

-- Responder alertas y atender pánicos también lo puede hacer la central
create or replace function public.alert_respond(p_alert_id uuid, p_kind text, p_note text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_note text := left(private.norm_text(p_note), 300);
  v_label text;
begin
  if p_kind not in ('ack', 'calling', 'help', 'on_way', 'text') then
    raise exception 'respuesta inválida' using errcode = '22023';
  end if;
  if p_kind = 'text' and v_note is null then
    raise exception 'escribe la respuesta' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or not coalesce(
       private.is_admin_of(a.company_id)
       or (private.user_role() = 'supervisor' and a.site_id is not null and private.sees_site(a.site_id))
       or private.monitor_company() = a.company_id, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.response_kind = p_kind and a.response_note is not distinct from v_note then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_label := case p_kind when 'on_way' then 'Voy en camino' when 'calling' then 'Lo llamo ahora'
                         when 'help' then 'Envío apoyo' when 'text' then 'Mensaje' else 'Entendido' end;
  update public.alerts
     set response_kind = p_kind, response_by = v_uid, response_name = v_name,
         response_note = v_note, response_at = now()
   where id = a.id;
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, 'respuesta',
            left(v_label || ' · ' || a.title || coalesce(' · ' || v_note, ''), 2000), now());
  end if;
  if a.guard_id is not null and a.guard_id <> v_uid then
    perform private.push_enqueue(
      a.guard_id, a.company_id, 'alert_response',
      'Su supervisor: ' || case when p_kind = 'text' then left(v_note, 80) else v_label end,
      coalesce(v_name || ' · ', '') || a.title || case when p_kind <> 'text' then coalesce(' · ' || v_note, '') else '' end,
      'alert_resp:' || a.id::text || ':' || p_kind || ':' || md5(coalesce(v_note, '')),
      jsonb_build_object('site_id', a.site_id, 'alert_id', a.id),
      interval '6 hours');
  end if;
end $$;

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
                                             where ss.site_id = e.site_id and ss.supervisor_id = v_uid))
       or private.monitor_company() = e.company_id, false) then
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
