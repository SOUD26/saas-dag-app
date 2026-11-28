-- Relevo: el supervisor responde "Entendido" al aviso (Isaac, 2026-11-27). Aditivo.
-- * relief_ack: el supervisor (o admin) marca que vio el aviso; queda en la bitácora del sitio (categoría
--   nueva 'relevo') y al guarda le llega "Su supervisor ya vio el aviso". No es la decisión: la alerta roja
--   de 1 hora sigue si nadie decide.
-- * relief_decide ahora también escribe en la bitácora qué se decidió.
-- * relief_status y guard_relief_status entregan quién dio "Entendido".

alter table public.site_log drop constraint site_log_category_check;
alter table public.site_log add constraint site_log_category_check check (category = any (array[
  'sin_novedad', 'novedad', 'incidente', 'mantenimiento', 'visita_supervisor', 'relevo']));

alter table public.shift_coverages add column if not exists acked_by uuid references public.profiles(id) on delete set null;
alter table public.shift_coverages add column if not exists acked_at timestamptz;

create or replace function public.relief_ack(p_post uuid)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_site uuid;
  v_company uuid;
  v_open public.shift_coverages%rowtype;
  c record;
  v_name text;
  v_post text;
begin
  select sp.site_id, s.company_id, sp.name into v_site, v_company, v_post
    from public.site_posts sp join public.sites s on s.id = sp.site_id where sp.id = p_post;
  if v_site is null or not coalesce(private.is_admin_of(v_company)
       or (private.user_role() = 'supervisor' and private.sees_site(v_site)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into v_open from public.shift_coverages where post_id = p_post and ended_at is null for update;
  if not found then
    -- Aún no pasan los 15 min: se abre el tramo ya (el guarda sigue en el puesto).
    select * into c from private.relief_check(p_post);
    if c.guard_id is null then
      raise exception 'no hay relevo pendiente en este puesto' using errcode = '22023';
    end if;
    insert into public.shift_coverages (company_id, site_id, post_id, shift_id, covering_id, kind,
                                        missing_guard_id, missing_shift_id, started_at)
    values (v_company, v_site, p_post, c.shift_id, c.guard_id, 'stayed', c.next_guard_id, c.next_shift_id, c.ends_at)
    returning * into v_open;
  end if;
  if v_open.acked_by is not null then
    return jsonb_build_object('acked', true, 'already', true);
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  update public.shift_coverages set acked_by = v_uid, acked_at = now() where id = v_open.id;
  insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at)
  values (gen_random_uuid(), v_company, v_site, p_post, v_uid, 'relevo',
          'Relevo no llegó · ' || coalesce(v_name, 'Supervisor') || ' vio el aviso (' || v_post || ').', now());
  perform private.push_enqueue(v_open.covering_id, v_company, 'relief_ack', 'Su supervisor ya vio el aviso',
    coalesce(v_name, 'Su supervisor') || ' está resolviendo el relevo. No deje el puesto.',
    'relief:' || coalesce(v_open.shift_id, v_open.id)::text || ':ack',
    jsonb_build_object('site_id', v_site, 'post_id', p_post), interval '2 hours');
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_company, v_uid, 'relief_acked', v_open.covering_id, p_post::text);
  return jsonb_build_object('acked', true);
end $$;

revoke execute on function public.relief_ack(uuid) from public, anon;
grant execute on function public.relief_ack(uuid) to authenticated;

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
  -- Queda en la bitácora del sitio.
  insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at)
  values (gen_random_uuid(), v_company, v_site, p_post, v_uid, 'relevo',
          'Relevo no llegó · ' || coalesce((select full_name from public.profiles where id = v_uid), 'Supervisor') ||
          case p_mode when 'stay' then ' decidió: sigue ' ||
                 coalesce((select full_name from public.profiles where id = v_open.covering_id), 'el mismo guarda') ||
                 ' hasta que llegue el relevo.'
               else ' va a cubrir el puesto.' end ||
          coalesce(' Nota: ' || v_note, ''),
          now());
  return jsonb_build_object('mode', p_mode);
end $$;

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
                                               'covering_name', cp.full_name, 'decided', sc.decided_by is not null,
                                               'acked_name', (select ap.full_name from public.profiles ap where ap.id = sc.acked_by))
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
           where sc.post_id = sp.id and sc.ended_at is null) as decided,
         (select sc.acked_by is not null from public.shift_coverages sc
           where sc.post_id = sp.id and sc.ended_at is null) as acked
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
    'acked', coalesce(r.acked, false),
    'state', case when r.cov_kind = 'supervisor' then 'supervisor'
                  when r.decided then 'stay' else 'waiting' end);
end $$;
