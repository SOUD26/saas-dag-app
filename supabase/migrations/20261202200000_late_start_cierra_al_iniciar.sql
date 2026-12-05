-- "El puesto sigue sin guarda (30 min)" seguía abierta horas después de que el guarda inició turno
-- (Isaac, 2026-12-02: Luisito inició a las 11:46 y la alerta de las 09:30 seguía roja). La alerta era
-- correcta a las 09:30, pero debe cerrarse sola cuando el guarda inicia turno, y dejar constancia de
-- la hora real de llegada (base para los reportes de llegadas tarde). Aditivo e idempotente.

alter table public.alert_messages drop constraint if exists alert_messages_author_role_check;
alter table public.alert_messages add constraint alert_messages_author_role_check
  check (author_role in ('staff', 'guard', 'supervisor', 'admin', 'monitor', 'system'));

-- Cierra las alertas "no ha iniciado su turno" / "sigue sin guarda" del guarda en ese sitio.
create or replace function private.late_start_close(p_guard uuid, p_site uuid, p_at timestamptz)
returns int
language plpgsql volatile security definer set search_path = '' as $$
declare
  r record;
  v_n int := 0;
  v_note text := 'El guarda inició turno a las ' || to_char(p_at at time zone private.photo_tz(), 'HH24:MI');
begin
  for r in
    update public.alerts a
       set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema', resolved_note = v_note
     where a.source = 'late_start' and a.guard_id = p_guard and a.site_id = p_site
       and a.resolved_at is null and a.created_at > p_at - interval '24 hours' and a.created_at <= p_at
    returning a.id, a.company_id, a.site_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, null, 'Sistema', 'system', 'resolved', 'Caso resuelto · ' || v_note);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function private.late_start_close(uuid, uuid, timestamptz) from public, anon, authenticated;

create or replace function private.late_start_close_trg() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    if new.kind = 'shift_start' then
      perform private.late_start_close(new.guard_id, new.site_id, coalesce(new.happened_at, new.created_at));
    end if;
  exception when others then
    raise warning 'late_start_close: %', sqlerrm;  -- nunca deshacer el inicio de turno
  end;
  return null;
end $$;
revoke all on function private.late_start_close_trg() from public, anon, authenticated;

drop trigger if exists trg_late_start_close on public.shift_verifications;
create trigger trg_late_start_close after insert on public.shift_verifications
  for each row execute function private.late_start_close_trg();

-- Lo que ya estaba abierto aunque el guarda ya inició turno.
select private.late_start_close(sv.guard_id, sv.site_id, coalesce(sv.happened_at, sv.created_at))
  from public.shift_verifications sv
 where sv.kind = 'shift_start' and sv.created_at > now() - interval '3 days'
   and exists (select 1 from public.alerts a
                where a.source = 'late_start' and a.guard_id = sv.guard_id and a.site_id = sv.site_id
                  and a.resolved_at is null);
