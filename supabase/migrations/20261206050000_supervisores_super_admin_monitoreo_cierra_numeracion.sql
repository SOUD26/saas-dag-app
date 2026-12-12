-- Tres arreglos de la prueba real del 2026-12-05 (grabación del administrador como súper admin):
-- 1) La tarjeta "Supervisores" fallaba siempre para el súper admin (no tiene empresa): ahora acepta la empresa elegida.
-- 2) Apagar "Exigir monitoreo 24/7" no cerraba el hueco ni la alerta roja "Sin monitoreo" ya abiertos.
-- 3) La numeración de casos gastaba un número por cada aviso repetido que la base descartaba
--    (Seguridad SL: 66 alertas y contador en 2646), además de tomar el candado global cada vez.

-- ---------- 1) supervisors_status(p_company) ----------
drop function if exists public.supervisors_status();
create or replace function public.supervisors_status(p_company uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  -- Operador de monitoreo y administrador de empresa: su empresa. Solo el súper admin (sin empresa) usa la elegida.
  v_company uuid := coalesce(private.monitor_company(), (select p.company_id from public.profiles p where p.id = v_uid), p_company);
  v_limit int;
begin
  if v_company is null or not coalesce(private.is_admin_of(v_company) or private.monitor_company() = v_company, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select supervisor_idle_minutes into v_limit from public.companies where id = v_company;
  return jsonb_build_object('limit_minutes', v_limit, 'supervisors', coalesce((
    select jsonb_agg(x order by (x ->> 'idle')::boolean desc, (x ->> 'unanswered')::int desc, x ->> 'name')
    from (
      select jsonb_build_object(
        'id', p.id, 'name', p.full_name,
        'sites', coalesce((select jsonb_agg(st.name order by st.name) from public.supervisor_sites ss
                            join public.sites st on st.id = ss.site_id and st.active
                           where ss.supervisor_id = p.id), '[]'::jsonb),
        'on_duty_sites', private.supervisor_sites_on_duty(p.id),
        'last_activity_at', private.supervisor_last_activity(p.id),
        'idle_minutes', case when private.supervisor_last_activity(p.id) is null then null
                             else floor(extract(epoch from now() - private.supervisor_last_activity(p.id)) / 60)::int end,
        'idle', private.supervisor_sites_on_duty(p.id) > 0
                and coalesce(private.supervisor_last_activity(p.id), '-infinity'::timestamptz) < now() - make_interval(mins => v_limit),
        'unanswered', (select count(*) from public.alerts a
                        where a.company_id = v_company and a.case_state in ('open', 'escalated')
                          and a.resolved_at is null and a.reviewed_at is null and a.first_response_at is null
                          and a.severity in ('red', 'orange') and a.source <> 'panic' and a.site_id is not null
                          and exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = p.id and ss.site_id = a.site_id))::int
      ) as x
      from public.profiles p
     where p.company_id = v_company and p.role::text = 'supervisor' and p.active
    ) q), '[]'::jsonb));
end $$;
revoke all on function public.supervisors_status(uuid) from public, anon;
grant execute on function public.supervisors_status(uuid) to authenticated;

-- ---------- 2) apagar la exigencia cierra el hueco y la alerta ----------
create or replace function public.set_monitoring(p_company uuid, p_required boolean, p_presence_minutes int default 20)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform private.module_require('monitoreo');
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

  -- Si ya no se exige monitoreo, lo que quedó abierto por no exigirlo se cierra con nota (no se borra nada).
  if not p_required then
    update public.monitor_gaps set ended_at = now() where company_id = p_company and ended_at is null;
    update public.alerts
       set case_state = 'closed', case_outcome = 'justified', review_pending = false, suggested_fault = null,
           case_note = 'La empresa dejó de exigir monitoreo 24/7.', closed_at = now(), closed_name = 'Sistema', closed_role = 'system',
           reviewed_at = coalesce(reviewed_at, now()), review_outcome = coalesce(review_outcome, 'justified')
     where company_id = p_company and case_state <> 'closed' and source = 'other' and title = 'Sin monitoreo';
  end if;
end $$;

-- ---------- 3) numeración: solo se numera lo que de verdad nace ----------
-- El disparador corre ANTES de saber si la base va a descartar el aviso (ON CONFLICT DO NOTHING). Las tareas
-- automáticas reintentan el mismo aviso cada minuto, y cada intento gastaba un número. Si el aviso ya existe
-- (misma clave source + source_id) no se numera ni se toma el candado: el insert se descarta igual.
-- Los números ya gastados no se tocan (el historial no se limpia); solo dejan de saltar desde ahora.
create or replace function private.alert_assign_case_no()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v int;
begin
  if new.case_no is null then
    if new.source_id is not null and exists (
         select 1 from public.alerts a where a.source = new.source and a.source_id = new.source_id) then
      return new;
    end if;
    -- Un solo candado para todos: quien numera primero termina y recién entonces numera el siguiente.
    perform pg_advisory_xact_lock(hashtextextended('saasdag.numeracion_casos', 0));
    insert into public.company_case_counter (company_id, last_no) values (new.company_id, 1)
    on conflict (company_id) do update set last_no = public.company_case_counter.last_no + 1
    returning last_no into v;
    new.case_no := v;
  end if;
  return new;
end $$;

-- Cancelar un permiso de obra también cierra el aviso "Permiso de obra por aprobar" del admin
-- (antes quedaba abierto para siempre y se acumulaba en el tablero).
create or replace function public.cancel_works_permit(p_id uuid)
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  w public.works_permits%rowtype;
begin
  select * into w from public.works_permits where id = p_id;
  if not found or not (private.is_unit_holder(w.unit_id) or private.manages_residents(w.site_id)) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  update public.works_permits set status = 'cancelled' where id = p_id and status in ('pending', 'approved');
  update public.visit_passes set active = false, cancelled_at = now() where permit_id = p_id;
  update public.alerts set reviewed_at = now(), reviewed_by = (select auth.uid()), review_outcome = 'justified',
         review_note = 'Cancelado por quien lo pidió'
   where source = 'works' and source_id = p_id and reviewed_at is null;
end $$;
