-- Condóminos, avisos de la administración (Isaac, 2026-11-28): push a los condóminos y muro de avisos
-- con historial; la administración ve cuántas casas lo leyeron.

create table public.site_notices (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  kind text not null default 'info',
  title text not null,
  body text,
  audience text not null default 'all',
  area_ids uuid[] not null default '{}',
  unit_ids uuid[] not null default '{}',
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  active boolean not null default true,
  constraint site_notices_kind_ck check (kind in ('info', 'urgent', 'outage', 'meeting')),
  constraint site_notices_audience_ck check (audience in ('all', 'areas', 'units')),
  constraint site_notices_title_len check (length(title) between 3 and 120),
  constraint site_notices_body_len check (body is null or length(body) <= 4000)
);
create index site_notices_site_idx on public.site_notices(site_id, created_at desc);
alter table public.site_notices enable row level security;

create table public.notice_reads (
  notice_id uuid not null references public.site_notices(id) on delete cascade,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  read_at timestamptz not null default now(),
  primary key (notice_id, profile_id)
);
alter table public.notice_reads enable row level security;
-- Sin políticas: todo por funciones.

-- ¿La casa está en el público del aviso? (los niveles incluyen sus subniveles)
create or replace function private.notice_targets_unit(n public.site_notices, p_unit uuid)
returns boolean
language sql
stable
security definer
set search_path to ''
as $$
  select case n.audience
    when 'all' then true
    when 'units' then p_unit = any (n.unit_ids)
    else exists (
      with recursive tree as (
        select a.id from public.site_areas a where a.id = any (n.area_ids)
        union
        select c.id from public.site_areas c join tree t on c.parent_id = t.id
      )
      select 1 from public.site_units u join tree t on t.id = u.area_id where u.id = p_unit)
  end
$$;

create policy site_notices_read on public.site_notices for select to authenticated using (
  private.manages_residents(site_id)
  or exists (select 1 from public.unit_members m join public.profiles p on p.id = m.profile_id and p.active
              where m.site_id = site_notices.site_id and m.profile_id = (select auth.uid()) and m.active
                and private.notice_targets_unit(site_notices, m.unit_id)));

create or replace function public.publish_notice(p_site uuid, p_data jsonb)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  s public.sites%rowtype;
  n public.site_notices%rowtype;
  v_kind text := coalesce(nullif(p_data ->> 'kind', ''), 'info');
  v_aud text := coalesce(nullif(p_data ->> 'audience', ''), 'all');
  v_title text := left(private.norm_text(p_data ->> 'title'), 120);
  v_body text := left(nullif(btrim(coalesce(p_data ->> 'body', '')), ''), 4000);
  v_areas uuid[] := '{}';
  v_units uuid[] := '{}';
  m record;
  v_people int := 0;
begin
  select * into s from public.sites where id = p_site;
  if not found or not private.manages_residents(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_kind not in ('info', 'urgent', 'outage', 'meeting') then raise exception 'Tipo de aviso inválido.' using errcode = '22023'; end if;
  if v_aud not in ('all', 'areas', 'units') then raise exception 'Destinatarios inválidos.' using errcode = '22023'; end if;
  if v_title is null or length(v_title) < 3 then raise exception 'Escriba el título del aviso.' using errcode = '22023'; end if;
  if v_aud = 'areas' then
    v_areas := array(select private.try_uuid(x) from jsonb_array_elements_text(coalesce(p_data -> 'area_ids', '[]')) t(x));
    if cardinality(v_areas) = 0 or exists (select 1 from unnest(v_areas) a(id)
         where id is null or not exists (select 1 from public.site_areas sa where sa.id = a.id and sa.site_id = p_site)) then
      raise exception 'Elija al menos una fase o torre de este sitio.' using errcode = '22023';
    end if;
  elsif v_aud = 'units' then
    v_units := array(select private.try_uuid(x) from jsonb_array_elements_text(coalesce(p_data -> 'unit_ids', '[]')) t(x));
    if cardinality(v_units) = 0 or exists (select 1 from unnest(v_units) u(id)
         where id is null or not exists (select 1 from public.site_units su where su.id = u.id and su.site_id = p_site)) then
      raise exception 'Elija al menos una casa de este sitio.' using errcode = '22023';
    end if;
  end if;

  insert into public.site_notices (company_id, site_id, kind, title, body, audience, area_ids, unit_ids, created_by)
  values (s.company_id, p_site, v_kind, v_title, v_body, v_aud, v_areas, v_units, (select auth.uid()))
  returning * into n;

  for m in
    select distinct mm.profile_id from public.unit_members mm
    join public.profiles p on p.id = mm.profile_id and p.active
    where mm.site_id = p_site and mm.active and private.notice_targets_unit(n, mm.unit_id)
  loop
    perform private.push_enqueue(m.profile_id, s.company_id, case when v_kind = 'urgent' then 'notice_urgent' else 'notice_resident' end,
      case v_kind when 'urgent' then '🔴 ' when 'outage' then '⚠️ ' when 'meeting' then '📅 ' else '' end || v_title,
      coalesce(left(v_body, 200), ''), 'notice:' || n.id || ':' || m.profile_id,
      jsonb_build_object('notice_id', n.id, 'site_id', p_site), interval '48 hours');
    v_people := v_people + 1;
  end loop;

  insert into public.audit_log (company_id, actor, action, detail)
  values (s.company_id, (select auth.uid()), 'notice_published', v_title || ' · ' || v_people || ' personas');
  return jsonb_build_object('id', n.id, 'people', v_people);
end $$;

create or replace function public.retract_notice(p_id uuid)
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  n public.site_notices%rowtype;
begin
  select * into n from public.site_notices where id = p_id;
  if not found or not private.manages_residents(n.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  update public.site_notices set active = false where id = p_id;
end $$;

-- Muro del condómino (de todas sus casas).
create or replace function public.my_notices()
returns jsonb
language sql
stable
security definer
set search_path to ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', n.id, 'kind', n.kind, 'title', n.title, 'body', n.body, 'created_at', n.created_at,
    'site', (select s.name from public.sites s where s.id = n.site_id),
    'read', exists (select 1 from public.notice_reads r where r.notice_id = n.id and r.profile_id = (select auth.uid())))
    order by n.created_at desc), '[]'::jsonb)
  from public.site_notices n
  where n.active and n.created_at > now() - interval '180 days'
    and exists (select 1 from public.unit_members m join public.profiles p on p.id = m.profile_id and p.active
                 where m.site_id = n.site_id and m.profile_id = (select auth.uid()) and m.active
                   and private.notice_targets_unit(n, m.unit_id))
$$;

create or replace function public.mark_notice_read(p_id uuid)
returns void
language plpgsql
security definer
set search_path to ''
as $$
begin
  if not exists (select 1 from public.site_notices n
                  join public.unit_members m on m.site_id = n.site_id and m.profile_id = (select auth.uid()) and m.active
                 where n.id = p_id and private.notice_targets_unit(n, m.unit_id)) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  insert into public.notice_reads (notice_id, profile_id) values (p_id, (select auth.uid()))
  on conflict do nothing;
end $$;

-- La administración: avisos con "leído por N de M casas".
create or replace function public.site_notices_admin(p_site uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $$
begin
  if not private.manages_residents(p_site) then raise exception 'no autorizado' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', n.id, 'kind', n.kind, 'title', n.title, 'body', n.body, 'audience', n.audience, 'created_at', n.created_at,
      'active', n.active,
      'by', (select p.full_name from public.profiles p where p.id = n.created_by),
      'units_total', (select count(distinct m.unit_id) from public.unit_members m
                       join public.profiles p on p.id = m.profile_id and p.active
                      where m.site_id = p_site and m.active and private.notice_targets_unit(n, m.unit_id)),
      'units_read', (select count(distinct m.unit_id) from public.unit_members m
                      join public.notice_reads r on r.profile_id = m.profile_id and r.notice_id = n.id
                     where m.site_id = p_site and m.active and private.notice_targets_unit(n, m.unit_id)))
      order by n.created_at desc)
    from public.site_notices n where n.site_id = p_site and n.created_at > now() - interval '180 days'), '[]'::jsonb);
end $$;

revoke all on function public.publish_notice(uuid, jsonb) from public, anon;
revoke all on function public.retract_notice(uuid) from public, anon;
revoke all on function public.my_notices() from public, anon;
revoke all on function public.mark_notice_read(uuid) from public, anon;
revoke all on function public.site_notices_admin(uuid) from public, anon;
grant execute on function public.publish_notice(uuid, jsonb) to authenticated;
grant execute on function public.retract_notice(uuid) to authenticated;
grant execute on function public.my_notices() to authenticated;
grant execute on function public.mark_notice_read(uuid) to authenticated;
grant execute on function public.site_notices_admin(uuid) to authenticated;
