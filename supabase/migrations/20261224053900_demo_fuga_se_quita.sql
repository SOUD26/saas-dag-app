-- DEMOSTRACIÓN TEMPORAL (PR 227): una función abierta que devuelve sitios de cualquier empresa, para ver que
-- matriz-local se pone en rojo. Se quita en el commit siguiente; no debe llegar a app-login.
create function public.zz_demo_fuga(p_company_id uuid) returns setof public.sites
language sql security definer set search_path = public as $$ select * from public.sites where company_id = p_company_id $$;
grant execute on function public.zz_demo_fuga(uuid) to anon, authenticated;
