-- El administrador de la empresa puede cubrir monitoreo con su propio usuario (decisión de Isaac, 2026-11-28).
-- Mismas reglas que un operador: turno, latido y presencia. Queda en monitor_events y audit_log.
-- No se toca private.monitor_company() (el administrador no pasa a ser "monitoreo" fuera de turno).

alter table public.monitor_shifts drop constraint if exists monitor_shifts_via_check;
alter table public.monitor_shifts add constraint monitor_shifts_via_check check (via in ('role', 'cover', 'admin'));

create or replace function private.monitor_actor_company() returns uuid
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select private.monitor_company()),
    (select p.company_id from public.profiles p
       join public.companies c on c.id = p.company_id
      where p.id = (select auth.uid()) and p.active and c.active and p.role = 'company_admin'))
$$;
revoke execute on function private.monitor_actor_company() from public, anon;
grant execute on function private.monitor_actor_company() to authenticated;

create or replace function public.monitor_start() returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_co uuid := private.monitor_actor_company();
  v_role public.app_role := private.user_role();
  v_id uuid := gen_random_uuid();
begin
  if v_co is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  update public.monitor_shifts set ended_at = now(), end_reason = 'reemplazado'
   where user_id = v_uid and ended_at is null;
  insert into public.monitor_shifts (id, company_id, user_id, via)
  values (v_id, v_co, v_uid, case v_role when 'monitoreo' then 'role' when 'company_admin' then 'admin' else 'cover' end);
  insert into public.monitor_events (company_id, user_id, kind, detail)
  values (v_co, v_uid, 'start', case when v_role = 'company_admin' then 'administrador cubre' end);
  if v_role = 'company_admin' then
    insert into public.audit_log (company_id, actor, action, detail)
    values (v_co, v_uid, 'monitor_admin_cover_started', 'el administrador inició turno de monitoreo');
  end if;
  return v_id;
end $$;

create or replace function public.monitor_beat(p_present boolean default true, p_missed boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_co uuid := private.monitor_actor_company();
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
