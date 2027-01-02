-- Se puede entrar sin el permiso "No molestar"; el administrador recibe una alerta amarilla (sin sonido),
-- que se cierra sola cuando el teléfono ya tiene el permiso. Como mucho una por persona cada 24 h.
create or replace function public.report_phone_setup(p_dnd boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  p public.profiles%rowtype;
  v_title constant text := 'Teléfono sin permiso «No molestar»';
begin
  if p_dnd is null then
    raise exception 'dato inválido' using errcode = '22023';
  end if;
  select * into p from public.profiles where id = v_uid and active;
  if not found or p.company_id is null or p.role::text not in ('guard', 'supervisor', 'company_admin', 'monitoreo') then
    return;
  end if;
  if p_dnd then
    update public.alerts set resolved_at = now(), resolved_note = 'El teléfono ya tiene el permiso.', resolved_name = 'Sistema'
     where company_id = p.company_id and source = 'other' and guard_id = v_uid and title = v_title
       and resolved_at is null and reviewed_at is null and case_state <> 'closed';
    return;
  end if;
  perform pg_advisory_xact_lock(hashtext('dnd:' || v_uid::text));
  if exists (select 1 from public.alerts
              where company_id = p.company_id and source = 'other' and guard_id = v_uid and title = v_title
                and (case_state <> 'closed' or created_at > now() - interval '24 hours')) then
    return;
  end if;
  insert into public.alerts (company_id, guard_id, source, source_id, severity, title, detail)
  values (p.company_id, v_uid, 'other', gen_random_uuid(), 'yellow', v_title,
          left(p.full_name || ' entró sin ese permiso: con el teléfono en «No molestar» la alarma de pánico podría no sonar.', 500));
end $$;
revoke all on function public.report_phone_setup(boolean) from public, anon;
grant execute on function public.report_phone_setup(boolean) to authenticated;