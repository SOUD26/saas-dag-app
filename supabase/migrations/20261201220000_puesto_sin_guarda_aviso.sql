-- Puesto sin guarda: aviso inmediato y alerta cuando el guarda no llega (observaciones de Isaac, 2026-11-28/29).
-- Aditivo. 1) "Puesto sin guarda" ahora suena en el celular del supervisor (o del admin si no hay supervisor)
-- y sale a los 5 min en vez de 15. 2) Alerta nueva "El guarda no ha iniciado su turno" (naranja a los
-- minutos de gracia, roja a los 30 min) con el mismo aviso.

alter table public.alerts drop constraint alerts_source_check;
alter table public.alerts add constraint alerts_source_check check (source = any (array[
  'verification', 'handover', 'round', 'panic', 'document', 'other', 'photo', 'photo_gap', 'relief',
  'overstay', 'curfew', 'works', 'late_start']));

-- El aviso de alertas ya excluía 'relief' porque el relevo tarde avisa por su lado.
-- "Puesto sin guarda" no tenía aviso propio: se incluye.
create or replace function private.alert_notify()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_site text;
  u uuid;
begin
  if new.severity not in ('red', 'orange') or new.source = 'panic'
     or (new.source = 'relief' and new.title <> 'Puesto sin guarda') then
    return new;
  end if;
  begin
  select s.name into v_site from public.sites s where s.id = new.site_id;
  for u in select * from private.alert_recipients(new.company_id, new.site_id) loop
    if u is distinct from new.guard_id then
      perform private.push_enqueue(
        u, new.company_id, 'alert',
        case new.severity when 'red' then '🔴 ' else '🟠 ' end || new.title,
        coalesce(v_site || ' · ', '') || coalesce(left(new.detail, 300), ''),
        'alert:' || new.id::text || ':' || u::text,
        jsonb_build_object('site_id', new.site_id, 'alert_id', new.id),
        interval '6 hours');
    end if;
  end loop;
  exception when others then
    raise warning 'alert_notify: %', sqlerrm;
  end;
  return new;
end $$;

-- "Puesto sin guarda" a los 5 min de entregar (antes 15). Es la misma función con un solo cambio.
create or replace function private.relief_tick()
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  p record;
  c record;
  l record;
  v_open public.shift_coverages%rowtype;
  v_late interval;
  v_name text;
  v_gname text;
  v_n int;
  v_alerts int := 0;
  v_cov int := 0;
begin
  for p in
    select sp.id, sp.site_id, sp.name, st.company_id
    from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
    where sp.active
  loop
    select * into c from private.relief_check(p.id);
    if c.guard_id is not null then
      v_late := now() - c.ends_at;
      select full_name into v_name from public.profiles where id = c.next_guard_id;
      select full_name into v_gname from public.profiles where id = c.guard_id;
      if v_late > interval '15 minutes' then
        -- El guarda sigue en el puesto: sus horas quedan registradas aunque nadie decida nada.
        insert into public.shift_coverages (company_id, site_id, post_id, shift_id, covering_id, kind,
                                            missing_guard_id, missing_shift_id, started_at)
        values (p.company_id, p.site_id, p.id, c.shift_id, c.guard_id, 'stayed',
                c.next_guard_id, c.next_shift_id, c.ends_at)
        on conflict (post_id) where ended_at is null do nothing;
        get diagnostics v_n = row_count;
        v_cov := v_cov + v_n;
        insert into public.alerts (company_id, site_id, post_id, guard_id, related_guard_id, source, source_id,
                                   severity, title, detail)
        values (p.company_id, p.site_id, p.id, c.guard_id, c.next_guard_id, 'relief',
                md5(c.shift_id::text || '|15')::uuid, 'orange', 'El relevo no llegó',
                p.name || ': ' || coalesce(v_name, 'nadie programado') || ' debía llegar a las ' ||
                to_char(c.ends_at at time zone private.photo_tz(), 'DD/MM HH24:MI') || '. ' ||
                coalesce(v_gname, 'El guarda') || ' sigue en el puesto.')
        on conflict (source, source_id) do nothing;
        get diagnostics v_n = row_count;
        v_alerts := v_alerts + v_n;
      end if;
      select * into v_open from public.shift_coverages where post_id = p.id and ended_at is null;
      if v_late > interval '60 minutes' and v_open.decided_by is null then
        insert into public.alerts (company_id, site_id, post_id, guard_id, related_guard_id, source, source_id,
                                   severity, title, detail)
        values (p.company_id, p.site_id, p.id, c.guard_id, c.next_guard_id, 'relief',
                md5(c.shift_id::text || '|60')::uuid, 'red', 'El relevo no llegó (1 hora sin decisión)',
                p.name || ': decida si sigue el mismo guarda o si el supervisor cubre.')
        on conflict (source, source_id) do nothing;
        get diagnostics v_n = row_count;
        v_alerts := v_alerts + v_n;
      end if;
      continue;
    end if;

    -- Puesto entregado y nadie lo recibió, con un turno programado ahora.
    select h.id, h.kind, h.actor_id, h.created_at into l
      from public.post_handovers h
     where h.post_id = p.id and h.kind in ('reception', 'delivery') and h.created_at > now() - interval '15 days'
     order by h.created_at desc, h.id desc limit 1;
    if found and l.kind = 'delivery' and l.created_at < now() - interval '5 minutes'
       and exists (select 1 from public.shifts x
                   where x.site_id = p.site_id and not x.cancelled and (x.post_id is null or x.post_id = p.id)
                     and x.starts_at <= now() and x.ends_at > now())
       and not exists (select 1 from public.shift_coverages sc
                       where sc.post_id = p.id and sc.ended_at is null and sc.kind = 'supervisor') then
      insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
      values (p.company_id, p.site_id, p.id, l.actor_id, 'relief', md5(l.id::text || '|empty')::uuid, 'red',
              'Puesto sin guarda',
              p.name || ': se entregó a las ' || to_char(l.created_at at time zone private.photo_tz(), 'DD/MM HH24:MI')
              || ' y nadie lo ha recibido.')
      on conflict (source, source_id) do nothing;
      get diagnostics v_n = row_count;
      v_alerts := v_alerts + v_n;
    end if;
  end loop;
  return jsonb_build_object('relief_alerts', v_alerts, 'coverages_opened', v_cov);
end $$;

-- ---------- El guarda no inició su turno ----------
create or replace function private.start_tick()
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  sh record;
  v_n int;
  v_alerts int := 0;
  v_late int;
begin
  for sh in
    select x.id, x.company_id, x.site_id, x.guard_id, x.starts_at, x.grace_minutes, p.full_name as gname,
           st.name as sname
      from public.shifts x
      join public.sites st on st.id = x.site_id and st.active
      join public.profiles p on p.id = x.guard_id and p.active
     where not x.cancelled
       and x.starts_at + make_interval(mins => x.grace_minutes) <= now()
       and x.ends_at > now()
       and x.starts_at > now() - interval '24 hours'
       and not exists (
         select 1 from public.shift_verifications sv
          where sv.guard_id = x.guard_id and sv.site_id = x.site_id and sv.kind = 'shift_start'
            and coalesce(sv.happened_at, sv.created_at) between x.starts_at - interval '2 hours' and x.ends_at)
  loop
    v_late := floor(extract(epoch from (now() - sh.starts_at)) / 60)::int;
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (sh.company_id, sh.site_id, sh.guard_id, 'late_start', md5(sh.id::text || '|late')::uuid, 'orange',
            'El guarda no ha iniciado su turno',
            sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
            to_char(sh.starts_at at time zone private.photo_tz(), 'HH24:MI') || ' y no ha iniciado turno.')
    on conflict (source, source_id) do nothing;
    get diagnostics v_n = row_count;
    v_alerts := v_alerts + v_n;
    if v_late >= 30 then
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
      values (sh.company_id, sh.site_id, sh.guard_id, 'late_start', md5(sh.id::text || '|30')::uuid, 'red',
              'El puesto sigue sin guarda (30 min)',
              sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
              to_char(sh.starts_at at time zone private.photo_tz(), 'HH24:MI') ||
              '. Confirme si viene o mande a alguien.')
      on conflict (source, source_id) do nothing;
      get diagnostics v_n = row_count;
      v_alerts := v_alerts + v_n;
    end if;
  end loop;
  return jsonb_build_object('late_start_alerts', v_alerts);
end $$;
revoke execute on function private.start_tick() from public, anon, authenticated;

select cron.schedule('start-tick', '*/5 * * * *', 'select private.start_tick()');
