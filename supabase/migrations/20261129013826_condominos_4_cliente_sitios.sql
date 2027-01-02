-- La cuenta de la administración del condominio (rol client) ve la lista de sus sitios.
create or replace function public.my_client_sites()
returns jsonb
language sql
stable
security definer
set search_path to ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'address', s.address,
           'units', (select count(*) from public.site_units u where u.site_id = s.id and u.active),
           'pending_works', (select count(*) from public.works_permits w where w.site_id = s.id and w.status = 'pending'))
           order by s.name), '[]'::jsonb)
  from public.sites s
  where private.user_role() = 'client' and s.client_id = private.user_client() and s.active and s.status = 'approved'
$$;
revoke all on function public.my_client_sites() from public, anon;
grant execute on function public.my_client_sites() to authenticated;

-- La ficha del documento retenido se ve en "Dentro" (lista del guarda y garita).
do $$
declare d text;
begin
  d := pg_get_functiondef('private.entry_apply_pass(uuid,jsonb)'::regprocedure);
  if position('ficha' in d) = 0 then
    d := replace(d, E'    destination = coalesce(u.label, destination),',
                    E'    destination = left(coalesce(u.label, destination) || coalesce('' · ficha '' || v_ticket, ''''), 200),');
    if position('ficha' in d) = 0 then raise exception 'no se pudo ajustar entry_apply_pass'; end if;
    execute d;
  end if;
end $$;
