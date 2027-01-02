-- Una recepción sin entrega y sin turno programado vence a las 14 h. En un puesto de turnos largos (24 h)
-- eso sacaba de turno al guarda a media jornada: ahora vence a las horas del puesto + 2, nunca antes de 14.
create or replace function private.post_holders(p_site uuid)
returns table(post_id uuid, post_name text, guard_id uuid, since timestamptz, stale boolean)
language sql stable security definer set search_path to '' as $$
  select l.post_id, sp.name, l.actor_id, l.created_at,
         (l.created_at <= now() - make_interval(hours => greatest(14, coalesce(sp.shift_hours, 12) + 2))
          and not exists (select 1 from public.shifts sh
                           where sh.guard_id = l.actor_id and sh.site_id = p_site and not coalesce(sh.cancelled, false)
                             and now() between sh.starts_at and sh.ends_at))
    from (select distinct on (h.post_id) h.post_id, h.kind, h.actor_id, h.created_at
            from public.post_handovers h
           where h.site_id = p_site and h.kind in ('reception', 'delivery')
             and h.created_at > now() - interval '15 days'
           order by h.post_id, h.created_at desc, h.id desc) l
    join public.site_posts sp on sp.id = l.post_id and sp.active
   where l.kind = 'reception'
$$;
revoke all on function private.post_holders(uuid) from public, anon, authenticated;