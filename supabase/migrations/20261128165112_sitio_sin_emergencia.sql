-- Alerta roja "Sitio sin números de emergencia" (decisión de Isaac, 2026-11-28):
-- todo sitio aprobado y activo debe tener al menos Policía y Bomberos cargados (site_emergency_numbers).
-- Si falta alguno, queda una alerta roja (la ven el supervisor, monitoreo y la administración, y el disparador
-- trg_alert_notify avisa) hasta que se llenen; al llenarlos se cierra sola.

create or replace function private.emergency_gap_tick() returns void
language plpgsql security definer set search_path = '' as $$
declare
  s record;
  v_missing text;
begin
  for s in
    select st.id, st.company_id, st.name,
           exists (select 1 from public.site_emergency_numbers n where n.site_id = st.id and n.active and n.kind = 'police') as has_police,
           exists (select 1 from public.site_emergency_numbers n where n.site_id = st.id and n.active and n.kind = 'fire') as has_fire
      from public.sites st
      join public.companies c on c.id = st.company_id
     where st.active and st.status = 'approved' and c.active
  loop
    v_missing := concat_ws(' y ', case when not s.has_police then 'Policía' end, case when not s.has_fire then 'Bomberos' end);
    begin
      if v_missing <> '' then
        insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail)
        values (s.company_id, s.id, 'other', s.id, 'red', 'Sitio sin números de emergencia',
                s.name || ': falta ' || v_missing || '. Si hay una emergencia el guarda no tendrá a quién llamar.')
        on conflict (source, source_id) do update
          set reviewed_at = null, reviewed_by = null, review_outcome = null, review_note = null,
              severity = 'red', created_at = now(), detail = excluded.detail
          where public.alerts.reviewed_at is not null;
        update public.alerts set detail = s.name || ': falta ' || v_missing || '. Si hay una emergencia el guarda no tendrá a quién llamar.'
         where source = 'other' and source_id = s.id and reviewed_at is null;
      else
        update public.alerts
           set reviewed_at = now(), review_outcome = 'justified', review_note = 'Se cargaron los números de emergencia.'
         where source = 'other' and source_id = s.id and reviewed_at is null
           and title = 'Sitio sin números de emergencia';
      end if;
    exception when others then
      null; -- un sitio con problema no debe frenar a los demás
    end;
  end loop;
end $$;
revoke all on function private.emergency_gap_tick() from public, anon, authenticated;

select cron.schedule('emergency-gap', '*/10 * * * *', 'select private.emergency_gap_tick()');
