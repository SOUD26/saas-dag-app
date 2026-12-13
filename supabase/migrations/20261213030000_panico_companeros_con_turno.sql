-- Compañeros de un pánico: también los guardas con TURNO iniciado en el sitio aunque no hayan recibido puesto (2026-12-13).
-- Antes solo contaban los que tenían un puesto recibido (post_holders). Un puesto tiene un solo titular, así que un
-- segundo guarda en la misma garita (apoyo) nunca se enteraba de un pánico. "Turno iniciado" = el estado central del
-- turno (private.shift_state) dice en_puesto / tarde / tarde_visto. Sigue sin avisarse al que lo activó.
create or replace function private.panic_peers(p_site uuid, p_sender uuid)
returns table (user_id uuid, post_name text)
language sql stable security definer set search_path = ''
as $$
  select distinct on (x.user_id) x.user_id, x.post_name
    from (
      -- 1) quien tiene un puesto recibido y vigente
      select h.guard_id as user_id, h.post_name, 1 as orden
        from private.post_holders(p_site) h
       where not coalesce(h.stale, false)
      union all
      -- 2) quien tiene el turno iniciado en este sitio, aunque no tenga puesto
      select sh.guard_id, 'turno'::text, 2
        from public.shifts sh
       where sh.site_id = p_site and not coalesce(sh.cancelled, false)
         and now() between sh.starts_at - interval '2 hours' and sh.ends_at
         and sh.id = private.shift_for(sh.guard_id, p_site, now())
         and private.shift_state(sh.id) ->> 'state' in ('en_puesto', 'tarde', 'tarde_visto')
    ) x
    join public.profiles pr on pr.id = x.user_id and pr.active and pr.role = 'guard'
   where x.user_id <> p_sender
   order by x.user_id, x.orden
$$;
revoke all on function private.panic_peers(uuid, uuid) from public, anon, authenticated;
