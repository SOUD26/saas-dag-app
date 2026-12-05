-- "El relevo no llegó" (Isaac, 2026-11-27). Aditivo.
-- El sitio nunca queda solo: si a la hora de fin del turno (pestaña Turnos) nadie recibió el puesto,
-- el guarda saliente ve "No deje el puesto", y el supervisor recibe alerta naranja a los 15 min y roja a la hora.
-- El supervisor decide: "que siga el mismo guarda" o "voy a cubrir yo".
-- Cada tramo cubierto queda en shift_coverages: quién cubrió, desde/hasta y a quién le tocaba.
-- En pantalla NO se llama "horas extra" (Isaac: no se sabe si la empresa las paga o si el guarda faltante
-- las repone). La tabla está pensada para el futuro módulo de planilla.
-- Si el guarda entrega y nadie recibe mientras hay un turno programado: alerta roja "Puesto sin guarda".

alter table public.alerts drop constraint alerts_source_check;
alter table public.alerts add constraint alerts_source_check check (source = any (array[
  'verification', 'handover', 'round', 'panic', 'document', 'other', 'photo', 'photo_gap', 'relief']));

create table public.shift_coverages (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  post_id uuid not null references public.site_posts(id) on delete cascade,
  shift_id uuid references public.shifts(id) on delete set null,          -- turno que terminó sin relevo
  covering_id uuid not null references public.profiles(id) on delete restrict,  -- quién cubrió (guarda o supervisor)
  kind text not null check (kind in ('stayed', 'supervisor')),           -- siguió el mismo guarda / cubrió el supervisor
  missing_guard_id uuid references public.profiles(id) on delete set null, -- a quién le tocaba (puede no haber nadie programado)
  missing_shift_id uuid references public.shifts(id) on delete set null,
  started_at timestamptz not null,
  ended_at timestamptz,                                                   -- null = sigue cubriendo
  decided_by uuid references public.profiles(id) on delete set null,     -- supervisor/admin que decidió
  decided_at timestamptz,
  note text check (note is null or length(note) <= 500),
  created_at timestamptz not null default now(),
  constraint shift_coverages_time_ck check (ended_at is null or ended_at >= started_at)
);
-- Un solo tramo abierto por puesto.
create unique index shift_coverages_open_uq on public.shift_coverages (post_id) where ended_at is null;
create index shift_coverages_company_idx on public.shift_coverages (company_id, started_at desc);
create index shift_coverages_covering_idx on public.shift_coverages (covering_id, started_at desc);
create index shift_coverages_missing_idx on public.shift_coverages (missing_guard_id, started_at desc);

alter table public.shift_coverages enable row level security;
create policy shift_coverages_select on public.shift_coverages for select to authenticated
  using (private.is_admin_of(company_id) or (private.user_role() = 'supervisor' and private.sees_site(site_id)));
revoke all on public.shift_coverages from anon;
revoke insert, update, delete, truncate, references, trigger on public.shift_coverages from authenticated;

-- ---------- Estado de un puesto ----------
-- Si el guarda que tiene el puesto ya pasó la hora de fin de su turno y nadie lo ha relevado,
-- devuelve su turno vencido y el del relevo esperado (si estaba programado).
create or replace function private.relief_check(p_post uuid)
returns table (guard_id uuid, received_at timestamptz, shift_id uuid, ends_at timestamptz,
               next_guard_id uuid, next_shift_id uuid)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_site uuid;
  l record;
  s record;
  n record;
begin
  select sp.site_id into v_site from public.site_posts sp where sp.id = p_post and sp.active;
  if v_site is null then return; end if;
  select h.kind, h.actor_id, h.created_at into l
    from public.post_handovers h
   where h.post_id = p_post and h.kind in ('reception', 'delivery') and h.created_at > now() - interval '15 days'
   order by h.created_at desc, h.id desc limit 1;
  if not found or l.kind <> 'reception' then return; end if;
  -- Si tiene otro turno programado ahora mismo, no hay relevo pendiente.
  if exists (select 1 from public.shifts x
             where x.guard_id = l.actor_id and x.site_id = v_site and not x.cancelled
               and (x.post_id is null or x.post_id = p_post)
               and x.starts_at <= now() and x.ends_at > now()) then
    return;
  end if;
  select x.id, x.ends_at into s from public.shifts x
   where x.guard_id = l.actor_id and x.site_id = v_site and not x.cancelled
     and (x.post_id is null or x.post_id = p_post)
     and x.ends_at <= now() and x.ends_at > now() - interval '3 days'
     and x.ends_at > l.created_at
   order by x.ends_at desc limit 1;
  if not found then return; end if;
  select x.id, x.guard_id into n from public.shifts x
   where x.site_id = v_site and not x.cancelled and x.guard_id is distinct from l.actor_id
     and (x.post_id is null or x.post_id = p_post)
     and x.starts_at between s.ends_at - interval '3 hours' and s.ends_at + interval '3 hours'
   order by abs(extract(epoch from x.starts_at - s.ends_at)) limit 1;
  return query select l.actor_id, l.created_at, s.id, s.ends_at, n.guard_id, n.id;
end $$;

-- ---------- Tarea programada (va dentro de photo-tick, cada 5 min; idempotente) ----------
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
    if found and l.kind = 'delivery' and l.created_at < now() - interval '15 minutes'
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

revoke execute on function private.relief_tick() from public, anon, authenticated;

-- Cierra los tramos cuando llega el relevo (o el guarda que cubría entrega).
create or replace function private.relief_close() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.kind = 'reception' then
    update public.shift_coverages set ended_at = greatest(new.created_at, started_at)
     where post_id = new.post_id and ended_at is null and covering_id <> new.actor_id;
  elsif new.kind = 'delivery' then
    update public.shift_coverages set ended_at = greatest(new.created_at, started_at)
     where post_id = new.post_id and ended_at is null and covering_id = new.actor_id and kind = 'stayed';
  end if;
  return null;
end $$;

create trigger trg_relief_close after insert on public.post_handovers
  for each row execute function private.relief_close();

-- ---------- Supervisor o admin decide ----------
-- p_mode: 'stay' = que siga el mismo guarda · 'supervisor' = el que decide va a cubrir.
create or replace function public.relief_decide(p_post uuid, p_mode text, p_note text default null)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_site uuid;
  v_company uuid;
  c record;
  v_open public.shift_coverages%rowtype;
  v_note text := left(nullif(btrim(coalesce(p_note, '')), ''), 500);
begin
  if p_mode is null or p_mode not in ('stay', 'supervisor') then
    raise exception 'decisión inválida' using errcode = '22023';
  end if;
  select sp.site_id, s.company_id into v_site, v_company
    from public.site_posts sp join public.sites s on s.id = sp.site_id where sp.id = p_post;
  if v_site is null or not coalesce(private.is_admin_of(v_company)
       or (private.user_role() = 'supervisor' and private.sees_site(v_site)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_mode = 'supervisor' and private.user_role() not in ('supervisor', 'company_admin') then
    raise exception 'solo un supervisor o administrador de la empresa puede cubrir' using errcode = '42501';
  end if;

  select * into v_open from public.shift_coverages where post_id = p_post and ended_at is null for update;
  if not found then
    -- Aún no pasan los 15 min: se abre el tramo ya.
    select * into c from private.relief_check(p_post);
    if c.guard_id is null then
      raise exception 'no hay relevo pendiente en este puesto' using errcode = '22023';
    end if;
    insert into public.shift_coverages (company_id, site_id, post_id, shift_id, covering_id, kind,
                                        missing_guard_id, missing_shift_id, started_at)
    values (v_company, v_site, p_post, c.shift_id, c.guard_id, 'stayed', c.next_guard_id, c.next_shift_id, c.ends_at)
    returning * into v_open;
  end if;

  if p_mode = 'stay' then
    update public.shift_coverages set decided_by = v_uid, decided_at = now(), note = coalesce(v_note, note)
     where id = v_open.id;
  elsif v_open.kind <> 'supervisor' then
    update public.shift_coverages set ended_at = greatest(now(), started_at), decided_by = v_uid, decided_at = now()
     where id = v_open.id;
    insert into public.shift_coverages (company_id, site_id, post_id, shift_id, covering_id, kind,
                                        missing_guard_id, missing_shift_id, started_at, decided_by, decided_at, note)
    values (v_company, v_site, p_post, v_open.shift_id, v_uid, 'supervisor', v_open.missing_guard_id,
            v_open.missing_shift_id, now(), v_uid, now(), v_note);
  end if;

  update public.alerts set reviewed_by = v_uid, reviewed_at = now(), review_outcome = 'justified',
         review_note = case p_mode when 'stay' then 'Sigue el mismo guarda hasta que llegue el relevo.'
                                   else 'El supervisor cubre el puesto.' end
   where source = 'relief' and reviewed_at is null and post_id = p_post
     and source_id in (md5(v_open.shift_id::text || '|15')::uuid, md5(v_open.shift_id::text || '|60')::uuid);
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_company, v_uid, 'relief_decided', v_open.covering_id, p_post::text || ' · ' || p_mode);
  return jsonb_build_object('mode', p_mode);
end $$;

-- Estado del relevo por puesto, para la ficha del sitio (admin y supervisor).
create or replace function public.relief_status(p_site uuid)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_company uuid;
begin
  select company_id into v_company from public.sites where id = p_site;
  if v_company is null or not coalesce(private.is_admin_of(v_company)
       or (private.user_role() = 'supervisor' and private.sees_site(p_site)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(x order by x->>'post_name') from (
      select jsonb_build_object(
        'post_id', sp.id, 'post_name', sp.name,
        'guard_name', g.full_name, 'expected_at', c.ends_at, 'missing_name', n.full_name,
        'coverage', (select jsonb_build_object('kind', sc.kind, 'started_at', sc.started_at,
                                               'covering_name', cp.full_name, 'decided', sc.decided_by is not null)
                     from public.shift_coverages sc left join public.profiles cp on cp.id = sc.covering_id
                     where sc.post_id = sp.id and sc.ended_at is null)) as x
      from public.site_posts sp
      left join lateral private.relief_check(sp.id) c on true
      left join public.profiles g on g.id = c.guard_id
      left join public.profiles n on n.id = c.next_guard_id
      where sp.site_id = p_site and sp.active
        and (c.guard_id is not null
             or exists (select 1 from public.shift_coverages sc where sc.post_id = sp.id and sc.ended_at is null))
    ) q), '[]'::jsonb);
end $$;

-- Para el guarda: ¿mi relevo está atrasado? Sin hablar de "horas extra".
create or replace function public.guard_relief_status(p_site uuid)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  r record;
begin
  if not private.photo_guard_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select sp.id, c.ends_at, n.full_name as missing_name,
         (select sc.kind from public.shift_coverages sc where sc.post_id = sp.id and sc.ended_at is null) as cov_kind,
         (select sc.decided_by is not null from public.shift_coverages sc
           where sc.post_id = sp.id and sc.ended_at is null) as decided
    into r
    from public.site_posts sp
    cross join lateral private.relief_check(sp.id) c
    left join public.profiles n on n.id = c.next_guard_id
   where sp.site_id = p_site and sp.active and c.guard_id = v_uid
   limit 1;
  if not found then
    return jsonb_build_object('late', false);
  end if;
  return jsonb_build_object(
    'late', true, 'post_id', r.id, 'expected_at', r.ends_at, 'missing_name', r.missing_name,
    'state', case when r.cov_kind = 'supervisor' then 'supervisor'
                  when r.decided then 'stay' else 'waiting' end);
end $$;

revoke execute on function public.relief_decide(uuid, text, text), public.relief_status(uuid),
  public.guard_relief_status(uuid) from public, anon;
grant execute on function public.relief_decide(uuid, text, text), public.relief_status(uuid),
  public.guard_relief_status(uuid) to authenticated;

-- Se engancha a la tarea de cada 5 minutos.
select cron.unschedule('relief-tick') where exists (select 1 from cron.job where jobname = 'relief-tick');
select cron.schedule('relief-tick', '*/5 * * * *', 'select private.relief_tick()');
