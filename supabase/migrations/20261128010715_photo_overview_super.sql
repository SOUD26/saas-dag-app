-- photo_overview: sin empresa (p_company null) devuelve todos los sitios que el usuario puede ver.
-- Antes el súper admin (sin empresa propia) no veía nada en la tarjeta de la ficha del sitio. Aditivo.
create or replace function public.photo_overview(p_company uuid default null)
returns table (site_id uuid, site_name text, enabled boolean, on_duty boolean, guard_name text,
               last_report_at timestamptz, minutes_since integer, limit_minutes integer,
               level text, in_rest boolean, pending integer, points integer)
language sql stable security definer set search_path = '' as $$
  with base as (
    select st.id, st.name, ps, d.guard_id, d.since,
           (select max(t.done_at) from public.photo_tasks t where t.site_id = st.id and t.status = 'done') as last_done
    from public.photo_settings ps
    join public.sites st on st.id = ps.site_id and st.active
    left join lateral private.photo_duty(st.id) d on true
    where (p_company is null or st.company_id = p_company)
      and private.photo_manages_site(st.id)
  )
  select b.id, b.name, (b.ps).enabled, b.guard_id is not null, g.full_name,
         b.last_done,
         case when b.guard_id is null then null else
           (extract(epoch from now() - greatest(b.last_done, (b.ps).enabled_at, b.since)) / 60)::int end,
         (case when private.photo_in_rest(b.ps, now()) then (b.ps).rest_gap_minutes else (b.ps).max_gap_minutes end
          + (b.ps).response_minutes)::int,
         case
           when not (b.ps).enabled or b.guard_id is null then 'off'
           when now() - greatest(b.last_done, (b.ps).enabled_at, b.since)
                > make_interval(mins => 2 * (case when private.photo_in_rest(b.ps, now()) then (b.ps).rest_gap_minutes
                                                  else (b.ps).max_gap_minutes end) + (b.ps).response_minutes) then 'red'
           when now() - greatest(b.last_done, (b.ps).enabled_at, b.since)
                > make_interval(mins => (case when private.photo_in_rest(b.ps, now()) then (b.ps).rest_gap_minutes
                                              else (b.ps).max_gap_minutes end) + (b.ps).response_minutes) then 'orange'
           else 'ok' end,
         private.photo_in_rest(b.ps, now()),
         (select count(*)::int from public.photo_tasks t
           where t.site_id = b.id and t.status = 'pending' and t.notify_at <= now()),
         (select count(*)::int from public.photo_points p where p.site_id = b.id and p.active)
  from base b
  left join public.profiles g on g.id = b.guard_id
  order by b.name
$$;
