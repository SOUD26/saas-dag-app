-- La cobertura del supervisor termina SOLA cuando el guarda inicia turno con GPS dentro del sitio (2026-12-04).
--
-- Regla de Isaac: el supervisor no se va antes; se libera cuando llega el guarda. Sin confirmación del supervisor
-- y sin alerta (un nuevo hecho "cover_ended" en shift_events, que es solo-agregar).
--   * Guarda inicia turno (verificación "shift_start", dentro del perímetro) o recibe el puesto (relevo con GPS
--     dentro del radio) -> las coberturas de supervisor/administrador de ese sitio ya empezadas se cierran.
--   * El turno "Cobertura:" que se creó al vuelo se cancela (si no, el supervisor quedaría "sin llegada").
--   * Quien cubría deja de salir "Cubriendo" (todo lo lee de shift_state / guard_covering / my_cover_pending).
--   * Administrador y monitoreo reciben aviso; el supervisor recibe "ya puede irse".
--   * En el caso queda: llegada del supervisor, llegada del guarda y cierre de la cobertura.
-- No se toca el inicio de turno del guarda: nunca se bloquea por haber una cobertura.

alter table public.shift_events drop constraint if exists shift_events_event_check;
alter table public.shift_events add constraint shift_events_event_check
  check (event in ('arrival', 'late_seen', 'absence_closed', 'delivered', 'covered', 'clock_flag', 'clock_review',
                   'cover_arrived', 'cover_arrival_failed', 'cover_ended'));
create unique index if not exists shift_events_cover_ended_uq
  on public.shift_events (ref_id) where event = 'cover_ended';

-- Una cobertura terminada cuenta como reemplazada: las lecturas que buscan "la última cobertura" la dejan fuera.
do $mig$
declare r record; d text;
begin
  for r in select p.oid, p.proname from pg_proc p
            where p.pronamespace in ('public'::regnamespace, 'private'::regnamespace)
              and p.prosrc like '%e2.event = ''covered''%'
  loop
    d := pg_get_functiondef(r.oid);
    d := replace(d, 'e2.event = ''covered''', 'e2.event in (''covered'', ''cover_ended'')');
    execute d;
  end loop;

  -- Estado del turno: la última cobertura, si no terminó.
  d := pg_get_functiondef('private.shift_state(uuid)'::regprocedure);
  if position('cover_ended' in d) > 0 then null;
  else
  if d !~ 'e\.event = ''covered'' and e\.shift_id = sh\.id\s+order by e\.happened_at desc limit 1\) cov on true' then
    raise exception 'shift_state cambió: revisar a mano';
  end if;
  d := regexp_replace(d,
    'select e\.\* from public\.shift_events e where e\.event = ''covered'' and e\.shift_id = sh\.id\s+order by e\.happened_at desc limit 1\) cov on true',
    'select e.* from (select x.* from public.shift_events x where x.event in (''covered'', ''cover_ended'') and x.shift_id = sh.id order by x.happened_at desc limit 1) e where e.event = ''covered'') cov on true');
  execute d;
  end if;

  -- "Llegué al sitio" de una cobertura que ya terminó: no se acepta.
  d := pg_get_functiondef('public.shift_cover_arrive(uuid,double precision,double precision)'::regprocedure);
  if position('cover_ended' in d) > 0 then return; end if;
  if position('if cov.id is null or cov.covered_by is distinct from v_uid then' in d) = 0 then
    raise exception 'shift_cover_arrive cambió: revisar a mano';
  end if;
  d := replace(d, 'if cov.id is null or cov.covered_by is distinct from v_uid then',
    'if cov.id is null or cov.covered_by is distinct from v_uid or exists (select 1 from public.shift_events x where x.event = ''cover_ended'' and x.ref_id = cov.id) then');
  execute d;
end $mig$;

-- ---------- Cerrar las coberturas del sitio cuando llega el guarda ----------
create or replace function private.cover_release(p_guard uuid, p_site uuid, p_ref uuid)
returns int
language plpgsql volatile security definer set search_path = ''
as $$
declare
  r record;
  l record;
  v_gname text;
  v_hm text := to_char(now() at time zone private.photo_tz(), 'HH24:MI');
  v_n int := 0;
  v_absent uuid;
  v_aname text;
  v_text text;
  v_ev uuid;
  u uuid;
begin
  select full_name into v_gname from public.profiles where id = p_guard and role::text = 'guard';
  if v_gname is null then return 0; end if;
  for r in
    select e.id as ev, e.company_id, e.shift_id, e.covered_by, e.covered_by_name, e.cover_from, e.cover_kind,
           e.needs_arrival, sh.guard_id as shift_guard, sh.notes, st.name as site_name,
           (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) as arrived_at
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and not coalesce(sh.cancelled, false) and sh.ends_at > now()
      join public.sites st on st.id = e.site_id
     where e.event = 'covered' and e.site_id = p_site and e.cover_kind in ('supervisor', 'admin')
       and e.covered_by is distinct from p_guard
       and coalesce(e.cover_from, e.happened_at) <= now()
       and not exists (select 1 from public.shift_events e2 where e2.event in ('covered', 'cover_ended') and e2.shift_id = e.shift_id
                        and e2.happened_at > e.happened_at)
  loop
    v_text := coalesce(r.covered_by_name, 'Quien cubría') || ' cubrió'
              || case when r.arrived_at is not null
                      then ' (llegó al sitio a las ' || to_char(r.arrived_at at time zone private.photo_tz(), 'HH24:MI') || ')'
                      else ' (iba en camino, no había marcado llegada)' end
              || '. ' || v_gname || ' inició turno a las ' || v_hm || ' con GPS dentro del sitio: la cobertura terminó sola.';
    insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name,
                                     actor_role, reason, ref_id, source_id)
    values (r.company_id, p_site, r.shift_id, r.shift_guard, 'cover_ended', 'app', clock_timestamp(), p_guard, v_gname, 'guard',
            left(v_text, 500), r.ev, r.ev)
    on conflict do nothing
    returning id into v_ev;
    if v_ev is null then continue; end if;
    v_n := v_n + 1;

    -- El turno de cobertura creado al vuelo ya cumplió: sin esto saldría "sin llegada" del supervisor.
    update public.shifts set cancelled = true
     where id = r.shift_id and coalesce(notes, '') like 'Cobertura:%';

    v_absent := case when coalesce(r.notes, '') not like 'Cobertura:%' and r.shift_guard is distinct from r.covered_by
                     then r.shift_guard end;
    select full_name into v_aname from public.profiles where id = v_absent;

    -- Si el supervisor iba en camino y nunca llegó, la alerta pasa al administrador igual que al llegar.
    for l in
      update public.alerts a
         set cover_state = 'cubierto', severity = 'yellow', case_state = 'escalated',
             escalated_at = coalesce(a.escalated_at, now()), escalated_name = coalesce(a.escalated_name, 'Sistema'),
             escalated_auto = coalesce(a.escalated_auto, true),
             guard_id = coalesce(v_absent, a.guard_id),
             suggested_fault = case when v_absent is not null then 'absent' else a.suggested_fault end,
             review_pending = case when v_absent is not null then true else a.review_pending end
       where a.cover_event = r.ev and a.cover_state in ('en_camino', 'tarde') and a.resolved_at is null
         and a.case_state <> 'closed'
      returning a.id, a.company_id, a.site_id
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, 'Sistema', 'system', 'escalated',
              'Puesto cubierto por el guarda' || case when v_aname is not null
                then ': falta decidir si la ausencia de ' || v_aname || ' fue falta o justificada.' else '.' end);
    end loop;

    -- En el caso queda todo: hora del guarda y cierre de la cobertura (la llegada del supervisor ya está en su línea de tiempo).
    for l in select a.id, a.company_id, a.site_id from public.alerts a
              where a.cover_event = r.ev and a.case_state <> 'closed'
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, 'Sistema', 'system', 'timeline', v_text);
    end loop;

    -- "Dijo que cubría y no ha llegado": ya no aplica, el guarda está en el puesto.
    for l in
      update public.alerts a
         set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema',
             resolved_note = v_gname || ' inició turno a las ' || v_hm
       where a.shift_id = r.shift_id and a.title = 'Dijo que cubría y no ha llegado' and a.resolved_at is null
      returning a.id, a.company_id, a.site_id
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, null, 'Sistema', 'system', 'resolved',
              'Caso resuelto · ' || v_gname || ' inició turno a las ' || v_hm);
    end loop;

    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (r.company_id, p_guard, 'shift_cover_ended', r.covered_by,
            r.site_name || ' · la cobertura de ' || coalesce(r.covered_by_name, '?') || ' terminó: ' || v_gname || ' inició turno a las ' || v_hm);

    perform private.cover_notify(v_ev, r.company_id, 'ended',
      '✅ ' || v_gname || ' ya está en ' || r.site_name,
      v_gname || ' inició turno a las ' || v_hm || '. ' || coalesce(r.covered_by_name, 'Quien cubría') || ' queda libre.',
      p_site, r.shift_id, p_guard, r.covered_by);
  end loop;
  return v_n;
end $$;
revoke all on function private.cover_release(uuid, uuid, uuid) from public, anon, authenticated;

-- El guarda inicia turno con GPS dentro del perímetro.
create or replace function private.cover_release_from_verification() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    if new.kind = 'shift_start' and coalesce(new.within_perimeter, false) and new.method in ('face', 'password_fallback') then
      perform private.cover_release(new.guard_id, new.site_id, new.id);
    end if;
  exception when others then
    raise warning 'cover_release_from_verification: %', sqlerrm;
  end;
  return null;
end $$;
revoke all on function private.cover_release_from_verification() from public, anon, authenticated;
drop trigger if exists trg_cover_release_verification on public.shift_verifications;
create trigger trg_cover_release_verification after insert on public.shift_verifications
  for each row execute function private.cover_release_from_verification();

-- El guarda recibe el puesto con GPS dentro del radio del sitio.
create or replace function private.cover_release_from_handover() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_site public.sites%rowtype; v_dist real;
begin
  begin
    if new.kind = 'reception' and new.actor_id is not null and new.lat is not null and new.lng is not null then
      select * into v_site from public.sites where id = new.site_id;
      v_dist := private.photo_distance(new.lat, new.lng, v_site.lat, v_site.lng);
      if v_dist is not null and v_dist <= coalesce(v_site.radius_m, 100) then
        perform private.cover_release(new.actor_id, new.site_id, new.id);
      end if;
    end if;
  exception when others then
    raise warning 'cover_release_from_handover: %', sqlerrm;
  end;
  return null;
end $$;
revoke all on function private.cover_release_from_handover() from public, anon, authenticated;
drop trigger if exists trg_cover_release_handover on public.post_handovers;
create trigger trg_cover_release_handover after insert on public.post_handovers
  for each row execute function private.cover_release_from_handover();
